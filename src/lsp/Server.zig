const std = @import("std");
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const json = std.json;
const Transport = @import("Transport.zig");
const ds = @import("doc_store.zig");
const DocStore = ds.DocStore;
const rpc = @import("rpc.zig");
const dc = @import("doc_store.zig");
const Document = dc.Document;
const tps = @import("types.zig");
const InitializeResult = tps.InitializeResult;
const ServerCapabilities = tps.ServerCapabilities;
const PublishDiagnosticParams = tps.PublishDiagnosticParams;
const diag = @import("diagnostics.zig");
const Diagnostic = diag.Diagnostic;
const cmp = @import("completion.zig");

const Self = @This();

gpa: Allocator,
transport: Transport,
docs: DocStore,
state: State = .waiting_initialize,

const State = enum { waiting_initialize, running, shutting_down };

pub fn init(gpa: Allocator, transport: Transport) Self {
    return .{
        .gpa = gpa,
        .transport = transport,
        .docs = .{ .gpa = gpa },
    };
}
pub fn deinit(self: *Self) void {
    self.docs.deinit();
}
pub fn run(self: *Self) !void {
    while (true) {
        const body = self.transport.readMessage() catch |e| switch (e) {
            error.EndOfStream => break,
            else => return e, // framing is lost, so nothing after this is readable
        };
        // free the body no matter how this iteration exits (incl. a parse error)
        defer self.gpa.free(body);

        var inc = rpc.parse(self.gpa, body) catch |e| {
            const code: i32 = if (e == error.InvalidRequest) -32600 else -32700;
            try rpc.writeError(&self.transport, self.gpa, null, code, @errorName(e));
            continue;
        };
        defer inc.deinit();

        if (std.mem.eql(u8, inc.msg.method, "exit")) break;

        // One bad message must not end the editor session.
        self.handle(inc.msg) catch |e| {
            std.log.warn("{s}: {t}", .{ inc.msg.method, e });
            if (inc.msg.id) |id|
                try rpc.writeError(&self.transport, self.gpa, id, -32603, @errorName(e));
        };
    }
}

const Method = enum {
    initialize,
    shutdown,
    @"textDocument/completion",
    @"textDocument/didOpen",
    @"textDocument/didChange",
    @"textDocument/didClose",
};

fn handle(self: *Self, msg: rpc.Message) !void {
    const method = std.meta.stringToEnum(Method, msg.method) orelse {
        // An unknown notification is ignored; an unknown request needs an answer.
        const id = msg.id orelse return;
        return rpc.writeError(&self.transport, self.gpa, id, -32601, "method not found");
    };
    switch (method) {
        .@"textDocument/didOpen" => return self.onDidOpen(msg.params),
        .@"textDocument/didChange" => return self.onDidChange(msg.params),
        .@"textDocument/didClose" => return self.onDidClose(msg.params),
        .initialize, .shutdown, .@"textDocument/completion" => {},
    }

    // a request MUST carry an id; a malformed id-less one gets an error, not a panic
    const id = msg.id orelse
        return rpc.writeError(&self.transport, self.gpa, null, -32600, "request requires an id");
    // After shutdown the only thing left to do is exit.
    if (self.state == .shutting_down)
        return rpc.writeError(&self.transport, self.gpa, id, -32600, "server is shutting down");
    switch (method) {
        .initialize => try self.onInitialize(id),
        .shutdown => try self.onShutdown(id),
        .@"textDocument/completion" => try self.onCompletion(id, msg.params),
        else => unreachable, // notifications returned above
    }
}
fn onInitialize(self: *Self, id: rpc.Message.Id) !void {
    try rpc.writeResponse(
        &self.transport,
        self.gpa,
        id,
        InitializeResult{ .capabilities = .{} }, // textDocumentSync defaults to 1 (Full)
    );
    self.state = .running;
}

fn onDidOpen(self: *Self, params: json.Value) !void {
    const parsed = try json.parseFromValue(
        tps.DidOpenParams,
        self.gpa,
        params,
        .{ .ignore_unknown_fields = true }, // clients send fields we don't model
    );
    defer parsed.deinit(); // upsert dupes the strings into the store; safe to free after
    const td = parsed.value.textDocument;
    const doc = try self.docs.upsert(td.uri, td.version, td.text);

    try self.compileAndPublish(doc);
}

fn onDidChange(self: *Self, params: json.Value) !void {
    const parsed = try json.parseFromValue(
        tps.DidChangeParams,
        self.gpa,
        params,
        .{ .ignore_unknown_fields = true }, // clients send fields we don't model
    );
    defer parsed.deinit();
    const changes = parsed.value.contentChanges;
    if (changes.len == 0) return;
    const lc = changes[changes.len - 1]; // Full sync: the last one is the whole text
    const td = parsed.value.textDocument;
    const doc = try self.docs.upsert(td.uri, td.version, lc.text);

    try self.compileAndPublish(doc);
}

fn onCompletion(self: *Self, id: rpc.Message.Id, params: json.Value) !void {
    const parsed = try json.parseFromValue(
        tps.CompletionParams,
        self.gpa,
        params,
        .{ .ignore_unknown_fields = true }, // clients send fields we don't model
    );
    defer parsed.deinit();

    var arena = ArenaAllocator.init(self.gpa);
    defer arena.deinit();

    const doc = self.docs.get(parsed.value.textDocument.uri) orelse
        return rpc.writeResponse(
            &self.transport,
            arena.allocator(),
            id,
            &[_]tps.CompletionItem{},
        );

    const byte = doc.lines.byteOf(parsed.value.position);
    const items = try cmp.complete(arena.allocator(), doc.src, byte);

    try rpc.writeResponse(&self.transport, arena.allocator(), id, items);
}

fn onDidClose(self: *Self, params: json.Value) !void {
    const parsed = try json.parseFromValue(
        tps.DidCloseParams,
        self.gpa,
        params,
        .{ .ignore_unknown_fields = true }, // clients send fields we don't model
    );
    defer parsed.deinit();
    const uri = parsed.value.textDocument.uri;

    self.docs.close(uri);
}
fn onShutdown(self: *Self, id: rpc.Message.Id) !void {
    self.state = .shutting_down;
    try rpc.writeResponse(&self.transport, self.gpa, id, null); // result: null, per the spec
}
fn compileAndPublish(self: *Self, doc: *Document) !void {
    var arena = ArenaAllocator.init(self.gpa);
    defer arena.deinit();

    const diags = try diag.collect(
        arena.allocator(),
        doc.src,
        doc.lines,
    );

    try rpc.writeNotification(
        &self.transport,
        arena.allocator(),
        "textDocument/publishDiagnostics",
        PublishDiagnosticParams{
            .uri = doc.uri,
            .diagnostics = diags,
        },
    );
}

// ============================================================================
// Tests
// ============================================================================
const testing = std.testing;

/// Run a whole session over in-memory pipes. Caller frees the server's output.
fn session(comptime bodies: []const []const u8) ![]u8 {
    comptime var input: []const u8 = "";
    inline for (bodies) |body|
        input = input ++ std.fmt.comptimePrint("Content-Length: {d}\r\n\r\n{s}", .{ body.len, body });

    var in: std.Io.Reader = .fixed(input);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var server = init(testing.allocator, .{ .in = &in, .out = &out.writer, .gpa = testing.allocator });
    defer server.deinit();
    try server.run();
    return out.toOwnedSlice();
}

fn expectContains(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) == null) {
        std.debug.print("missing {s}\nin {s}\n", .{ needle, haystack });
        return error.TestExpectedContains;
    }
}

test "shutdown is answered with a null result" {
    const out = try session(&.{
        \\{"jsonrpc":"2.0","id":7,"method":"shutdown"}
        ,
        \\{"jsonrpc":"2.0","method":"exit"}
    });
    defer testing.allocator.free(out);
    try expectContains(out,
        \\{"jsonrpc":"2.0","id":7,"result":null}
    );
}

test "a bad message gets an error and the session goes on" {
    const out = try session(&.{
        "{not json",
        \\{"jsonrpc":"2.0","id":1,"method":"textDocument/completion","params":{}}
        ,
        \\{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"a","version":1},"contentChanges":[]}}
        ,
        \\{"jsonrpc":"2.0","id":2,"method":"textDocument/hover"}
        ,
        \\{"jsonrpc":"2.0","id":"abc","method":"initialize","params":{}}
    });
    defer testing.allocator.free(out);
    try expectContains(out, "-32700");
    try expectContains(out, "-32603");
    try expectContains(out, "-32601");
    try expectContains(out,
        \\"id":"abc","result"
    );
}
