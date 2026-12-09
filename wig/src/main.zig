const std = @import("std");

const Allocator = std.mem.Allocator;

// ---------------------------------------------------------------------------
// Tokens and lexer
// ---------------------------------------------------------------------------

const TokenKind = enum { ident, int, string, sym, eof };

const Token = struct {
    kind: TokenKind,
    text: []const u8,
    value: i64 = 0,
    str: []const u8 = "",
    line: u32,
    col: u32,
};

const Ctx = struct {
    alloc: Allocator,
    path: []const u8,

    fn fail(self: *Ctx, tok: ?Token, comptime fmt: []const u8, args: anytype) error{Compile} {
        const msg: []const u8 = std.fmt.allocPrint(self.alloc, fmt, args) catch "out of memory";

        if (tok) |t| {
            std.debug.print("{s}:{d}:{d}: error: {s}\n", .{ self.path, t.line, t.col, msg });
        } else {
            std.debug.print("{s}: error: {s}\n", .{ self.path, msg });
        }

        return error.Compile;
    }
};

const symbols2 = [_][]const u8{ "==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=" };
const symbols1 = "(){}:;,=+-*/%<>!.";

const Lexer = struct {
    ctx: *Ctx,
    src: []const u8,
    i: usize = 0,
    line: u32 = 1,
    col: u32 = 1,

    fn tokenize(self: *Lexer) ![]Token {
        var list: std.ArrayList(Token) = .empty;

        while (self.i < self.src.len) {
            if (try self.next()) |tok| {
                try list.append(self.ctx.alloc, tok);
            }
        }

        try list.append(self.ctx.alloc, .{
            .kind = .eof,
            .text = "",
            .line = self.line,
            .col = self.col,
        });

        return list.toOwnedSlice(self.ctx.alloc);
    }

    fn next(self: *Lexer) !?Token {
        while (self.i < self.src.len) {
            const c = self.src[self.i];

            if (c == ' ' or c == '\t' or c == '\r') {
                self.i += 1;
                self.col += 1;

                continue;
            }

            if (c == '\n') {
                self.i += 1;
                self.line += 1;
                self.col = 1;

                continue;
            }

            if (c == '/' and self.i + 1 < self.src.len and self.src[self.i + 1] == '/') {
                while (self.i < self.src.len and self.src[self.i] != '\n') self.i += 1;

                continue;
            }

            const start_line = self.line;
            const start_col = self.col;

            if (std.ascii.isDigit(c)) {
                var j = self.i;
                var base: u8 = 10;

                if (c == '0' and j + 1 < self.src.len and (self.src[j + 1] == 'x' or self.src[j + 1] == 'X')) {
                    base = 16;
                    j += 2;
                }

                var value: i64 = 0;
                var digits: usize = 0;

                while (j < self.src.len) {
                    const d = self.src[j];

                    if (d == '_') {
                        j += 1;

                        continue;
                    }

                    const digit: ?u8 = if (base == 16)
                        hexVal(d)
                    else if (d >= '0' and d <= '9')
                        d - '0'
                    else
                        null;

                    if (digit == null) break;

                    value = value * base + digit.?;
                    digits += 1;
                    j += 1;
                }

                if (digits == 0) return self.ctx.fail(.{ .kind = .int, .text = "", .line = start_line, .col = start_col }, "bad integer literal", .{});

                const text = self.src[self.i..j];

                self.col += @intCast(j - self.i);
                self.i = j;

                return Token{ .kind = .int, .text = text, .value = value, .line = start_line, .col = start_col };
            }

            if (std.ascii.isAlphabetic(c) or c == '_') {
                var j = self.i + 1;

                while (j < self.src.len and (std.ascii.isAlphanumeric(self.src[j]) or self.src[j] == '_')) j += 1;

                const text = self.src[self.i..j];

                self.col += @intCast(j - self.i);
                self.i = j;

                return Token{ .kind = .ident, .text = text, .line = start_line, .col = start_col };
            }

            if (c == '"') {
                const data = try self.decodeString(start_line, start_col);

                return Token{ .kind = .string, .text = "", .str = data, .line = start_line, .col = start_col };
            }

            if (self.i + 1 < self.src.len) {
                const two = self.src[self.i .. self.i + 2];

                for (symbols2) |sym| {
                    if (std.mem.eql(u8, two, sym)) {
                        self.i += 2;
                        self.col += 2;

                        return Token{ .kind = .sym, .text = sym, .line = start_line, .col = start_col };
                    }
                }
            }

            if (std.mem.indexOfScalar(u8, symbols1, c) != null) {
                self.i += 1;
                self.col += 1;

                return Token{ .kind = .sym, .text = self.src[self.i - 1 .. self.i], .line = start_line, .col = start_col };
            }

            return self.ctx.fail(.{ .kind = .sym, .text = "", .line = start_line, .col = start_col }, "unexpected character {c}", .{c});
        }

        return null;
    }

    fn decodeString(self: *Lexer, start_line: u32, start_col: u32) ![]const u8 {
        var buf: std.ArrayList(u8) = .empty;

        self.i += 1;
        self.col += 1;

        while (self.i < self.src.len) {
            const c = self.src[self.i];

            if (c == '"') {
                self.i += 1;
                self.col += 1;

                return buf.toOwnedSlice(self.ctx.alloc);
            }

            if (c == '\n') break;

            if (c == '\\') {
                self.i += 1;
                self.col += 1;

                if (self.i >= self.src.len) break;

                const e = self.src[self.i];

                switch (e) {
                    'n' => try buf.append(self.ctx.alloc, 10),
                    't' => try buf.append(self.ctx.alloc, 9),
                    'r' => try buf.append(self.ctx.alloc, 13),
                    '0' => try buf.append(self.ctx.alloc, 0),
                    '\\' => try buf.append(self.ctx.alloc, 92),
                    '"' => try buf.append(self.ctx.alloc, 34),
                    'x' => {
                        if (self.i + 2 >= self.src.len) break;

                        const hi = hexVal(self.src[self.i + 1]) orelse break;
                        const lo = hexVal(self.src[self.i + 2]) orelse break;

                        try buf.append(self.ctx.alloc, hi * 16 + lo);

                        self.i += 3;
                        self.col += 3;

                        continue;
                    },
                    else => return self.ctx.fail(.{ .kind = .string, .text = "", .line = start_line, .col = start_col }, "unknown escape \\{c}", .{e}),
                }

                self.i += 1;
                self.col += 1;

                continue;
            }

            try buf.append(self.ctx.alloc, c);

            self.i += 1;
            self.col += 1;
        }

        return self.ctx.fail(.{ .kind = .string, .text = "", .line = start_line, .col = start_col }, "unterminated string", .{});
    }
};

fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

// ---------------------------------------------------------------------------
// AST
// ---------------------------------------------------------------------------

const Type = enum { i32, void };

const UnOp = enum { neg, not };

const BinOp = enum { add, sub, mul, div, mod, eq, ne, lt, le, gt, ge, and_, or_ };

const AssignOp = enum { set, add, sub, mul, div };

const Expr = union(enum) {
    int: i64,
    str: []const u8,
    ident: []const u8,
    unary: struct { op: UnOp, expr: *Expr },
    binary: struct { op: BinOp, left: *Expr, right: *Expr },
    call: struct { name: []const u8, args: []*Expr },
};

const Block = []*Stmt;

const Stmt = union(enum) {
    var_decl: struct { name: []const u8, init: ?*Expr },
    assign: struct { target: []const u8, op: AssignOp, value: *Expr },
    expr: *Expr,
    if_: struct { cond: *Expr, then_block: Block, else_stmt: ?*Stmt },
    while_: struct { cond: *Expr, body: Block },
    return_: ?*Expr,
    break_,
    continue_,
    block: Block,
    nop,
};

const Param = struct { name: []const u8, typ: Type };

const FuncDecl = struct {
    name: []const u8,
    params: []Param,
    ret: Type,
    body: ?Block,
    exported: bool,
    extern_: bool,
};

const Item = union(enum) {
    const_decl: struct { name: []const u8, expr: *Expr },
    global: struct { name: []const u8, init: ?*Expr },
    func: FuncDecl,
};

const Program = []Item;

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

const reserved = [_][]const u8{
    "const",  "var",   "fn",       "export", "extern", "if",  "else", "while",
    "return", "break", "continue", "true",   "false",  "and", "or",   "not",
    "wex",
};

fn isReserved(text: []const u8) bool {
    for (reserved) |word| {
        if (std.mem.eql(u8, text, word)) return true;
    }

    return false;
}

fn isTypeName(text: []const u8) bool {
    return std.mem.eql(u8, text, "i32") or std.mem.eql(u8, text, "u32") or
        std.mem.eql(u8, text, "bool") or std.mem.eql(u8, text, "void");
}

const Error = error{ Compile, OutOfMemory };

const Parser = struct {
    ctx: *Ctx,
    toks: []Token,
    i: usize = 0,

    fn peek(self: *Parser, n: usize) Token {
        const idx = self.i + n;

        return if (idx < self.toks.len) self.toks[idx] else self.toks[self.toks.len - 1];
    }

    fn at(self: *Parser, text: []const u8) bool {
        return std.mem.eql(u8, self.peek(0).text, text);
    }

    fn accept(self: *Parser, text: []const u8) bool {
        if (self.at(text)) {
            self.i += 1;

            return true;
        }

        return false;
    }

    fn expect(self: *Parser, text: []const u8) !Token {
        const tok = self.peek(0);

        if (!std.mem.eql(u8, tok.text, text)) {
            return self.ctx.fail(tok, "expected '{s}', got '{s}'", .{ text, tok.text });
        }

        self.i += 1;

        return tok;
    }

    fn expectIdent(self: *Parser) ![]const u8 {
        const tok = self.peek(0);

        if (tok.kind != .ident or isReserved(tok.text)) {
            return self.ctx.fail(tok, "expected an identifier", .{});
        }

        self.i += 1;

        return tok.text;
    }

    fn parseType(self: *Parser) !Type {
        const tok = self.peek(0);

        if (tok.kind != .ident or !isTypeName(tok.text)) {
            return self.ctx.fail(tok, "expected a type (i32, u32, bool or void)", .{});
        }

        self.i += 1;

        return if (std.mem.eql(u8, tok.text, "void")) .void else .i32;
    }

    fn mkExpr(self: *Parser, expr: Expr) !*Expr {
        const p = try self.ctx.alloc.create(Expr);

        p.* = expr;

        return p;
    }

    fn mkStmt(self: *Parser, stmt: Stmt) !*Stmt {
        const p = try self.ctx.alloc.create(Stmt);

        p.* = stmt;

        return p;
    }

    fn parseProgram(self: *Parser) !Program {
        var items: std.ArrayList(Item) = .empty;

        while (self.peek(0).kind != .eof) {
            if (self.accept("const")) {
                const name = try self.expectIdent();

                if (self.accept(":")) _ = try self.parseType();

                _ = try self.expect("=");

                const expr = try self.parseExpr();

                _ = try self.expect(";");
                try items.append(self.ctx.alloc, .{ .const_decl = .{ .name = name, .expr = expr } });
            } else if (self.accept("var")) {
                const name = try self.expectIdent();

                if (self.accept(":")) _ = try self.parseType();

                var init: ?*Expr = null;

                if (self.accept("=")) init = try self.parseExpr();

                _ = try self.expect(";");
                try items.append(self.ctx.alloc, .{ .global = .{ .name = name, .init = init } });
            } else if (self.accept("export")) {
                _ = try self.expect("fn");
                try items.append(self.ctx.alloc, .{ .func = try self.parseFn(true, false) });
            } else if (self.accept("extern")) {
                _ = try self.expect("fn");
                try items.append(self.ctx.alloc, .{ .func = try self.parseFn(false, true) });
            } else if (self.accept("fn")) {
                try items.append(self.ctx.alloc, .{ .func = try self.parseFn(false, false) });
            } else {
                const tok = self.peek(0);

                return self.ctx.fail(tok, "unexpected top-level token '{s}'", .{tok.text});
            }
        }

        return items.toOwnedSlice(self.ctx.alloc);
    }

    fn parseFn(self: *Parser, export_: bool, extern_: bool) !FuncDecl {
        const name = try self.expectIdent();

        _ = try self.expect("(");

        var params: std.ArrayList(Param) = .empty;

        if (!self.at(")")) {
            while (true) {
                const pname = try self.expectIdent();

                _ = try self.expect(":");

                const ptype = try self.parseType();

                if (ptype == .void) return self.ctx.fail(self.peek(0), "parameter cannot be void", .{});

                try params.append(self.ctx.alloc, .{ .name = pname, .typ = ptype });

                if (!self.accept(",")) break;
            }
        }

        _ = try self.expect(")");

        var ret: Type = .void;

        if (self.accept(":")) {
            ret = try self.parseType();
        } else if (self.peek(0).kind == .ident and isTypeName(self.peek(0).text)) {
            ret = try self.parseType();
        }

        if (extern_) {
            _ = try self.expect(";");

            return .{ .name = name, .params = try params.toOwnedSlice(self.ctx.alloc), .ret = ret, .body = null, .exported = export_, .extern_ = true };
        }

        const body = try self.parseBlock();

        return .{ .name = name, .params = try params.toOwnedSlice(self.ctx.alloc), .ret = ret, .body = body, .exported = export_, .extern_ = false };
    }

    fn parseBlock(self: *Parser) !Block {
        _ = try self.expect("{");

        var stmts: std.ArrayList(*Stmt) = .empty;

        while (!self.at("}")) {
            if (self.peek(0).kind == .eof) return self.ctx.fail(self.peek(0), "unterminated block", .{});

            try stmts.append(self.ctx.alloc, try self.parseStmt());
        }

        _ = try self.expect("}");

        return stmts.toOwnedSlice(self.ctx.alloc);
    }

    fn parseStmt(self: *Parser) Error!*Stmt {
        if (self.accept("var")) {
            const name = try self.expectIdent();

            if (self.accept(":")) _ = try self.parseType();

            var init: ?*Expr = null;

            if (self.accept("=")) init = try self.parseExpr();

            _ = try self.expect(";");

            return self.mkStmt(.{ .var_decl = .{ .name = name, .init = init } });
        }

        if (self.accept("if")) {
            const cond = try self.parseExpr();
            const then_block = try self.parseBlock();

            var else_stmt: ?*Stmt = null;

            if (self.accept("else")) {
                if (self.at("if")) {
                    else_stmt = try self.parseStmt();
                } else {
                    else_stmt = try self.mkStmt(.{ .block = try self.parseBlock() });
                }
            }

            return self.mkStmt(.{ .if_ = .{ .cond = cond, .then_block = then_block, .else_stmt = else_stmt } });
        }

        if (self.accept("while")) {
            const cond = try self.parseExpr();

            return self.mkStmt(.{ .while_ = .{ .cond = cond, .body = try self.parseBlock() } });
        }

        if (self.accept("return")) {
            var value: ?*Expr = null;

            if (!self.at(";")) value = try self.parseExpr();

            _ = try self.expect(";");

            return self.mkStmt(.{ .return_ = value });
        }

        if (self.accept("break")) {
            _ = try self.expect(";");

            return self.mkStmt(.break_);
        }

        if (self.accept("continue")) {
            _ = try self.expect(";");

            return self.mkStmt(.continue_);
        }

        if (self.at("{")) {
            return self.mkStmt(.{ .block = try self.parseBlock() });
        }

        if (self.accept(";")) {
            return self.mkStmt(.nop);
        }

        if (self.peek(0).kind == .ident and !isReserved(self.peek(0).text)) {
            const op_text = self.peek(1).text;

            if (assignOp(op_text)) |op| {
                const target = try self.expectIdent();

                self.i += 1;

                const value = try self.parseExpr();

                _ = try self.expect(";");

                return self.mkStmt(.{ .assign = .{ .target = target, .op = op, .value = value } });
            }
        }

        const expr = try self.parseExpr();

        _ = try self.expect(";");

        return self.mkStmt(.{ .expr = expr });
    }

    fn parseExpr(self: *Parser) Error!*Expr {
        return self.parseOr();
    }

    fn parseOr(self: *Parser) !*Expr {
        var left = try self.parseAnd();

        while (self.at("or") or self.at("||")) {
            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = .or_, .left = left, .right = try self.parseAnd() } });
        }

        return left;
    }

    fn parseAnd(self: *Parser) !*Expr {
        var left = try self.parseEquality();

        while (self.at("and") or self.at("&&")) {
            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = .and_, .left = left, .right = try self.parseEquality() } });
        }

        return left;
    }

    fn parseEquality(self: *Parser) !*Expr {
        var left = try self.parseComparison();

        while (self.at("==") or self.at("!=")) {
            const op: BinOp = if (self.at("==")) .eq else .ne;

            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = op, .left = left, .right = try self.parseComparison() } });
        }

        return left;
    }

    fn parseComparison(self: *Parser) !*Expr {
        var left = try self.parseAdditive();

        while (self.at("<") or self.at("<=") or self.at(">") or self.at(">=")) {
            const op: BinOp = if (self.at("<")) .lt else if (self.at("<=")) .le else if (self.at(">")) .gt else .ge;

            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = op, .left = left, .right = try self.parseAdditive() } });
        }

        return left;
    }

    fn parseAdditive(self: *Parser) !*Expr {
        var left = try self.parseMultiplicative();

        while (self.at("+") or self.at("-")) {
            const op: BinOp = if (self.at("+")) .add else .sub;

            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = op, .left = left, .right = try self.parseMultiplicative() } });
        }

        return left;
    }

    fn parseMultiplicative(self: *Parser) !*Expr {
        var left = try self.parseUnary();

        while (self.at("*") or self.at("/") or self.at("%")) {
            const op: BinOp = if (self.at("*")) .mul else if (self.at("/")) .div else .mod;

            self.i += 1;
            left = try self.mkExpr(.{ .binary = .{ .op = op, .left = left, .right = try self.parseUnary() } });
        }

        return left;
    }

    fn parseUnary(self: *Parser) !*Expr {
        if (self.at("-") or self.at("!") or self.at("not")) {
            const op: UnOp = if (self.at("-")) .neg else .not;

            self.i += 1;

            return self.mkExpr(.{ .unary = .{ .op = op, .expr = try self.parseUnary() } });
        }

        return self.parsePrimary();
    }

    fn parsePrimary(self: *Parser) !*Expr {
        const tok = self.peek(0);

        if (tok.kind == .int) {
            self.i += 1;

            return self.mkExpr(.{ .int = tok.value });
        }

        if (tok.kind == .string) {
            self.i += 1;

            return self.mkExpr(.{ .str = tok.str });
        }

        if (std.mem.eql(u8, tok.text, "true")) {
            self.i += 1;

            return self.mkExpr(.{ .int = 1 });
        }

        if (std.mem.eql(u8, tok.text, "false")) {
            self.i += 1;

            return self.mkExpr(.{ .int = 0 });
        }

        if (tok.kind == .ident and std.mem.eql(u8, tok.text, "wex")) {
            self.i += 1;
            _ = try self.expect(".");

            const member = try self.expectIdent();
            const name = try std.fmt.allocPrint(self.ctx.alloc, "wex.{s}", .{member});

            if (self.accept("(")) {
                var args: std.ArrayList(*Expr) = .empty;

                if (!self.at(")")) {
                    while (true) {
                        try args.append(self.ctx.alloc, try self.parseExpr());

                        if (!self.accept(",")) break;
                    }
                }

                _ = try self.expect(")");

                return self.mkExpr(.{ .call = .{ .name = name, .args = try args.toOwnedSlice(self.ctx.alloc) } });
            }

            return self.mkExpr(.{ .ident = name });
        }

        if (tok.kind == .ident and !isReserved(tok.text)) {
            const name = try self.expectIdent();

            if (self.accept("(")) {
                var args: std.ArrayList(*Expr) = .empty;

                if (!self.at(")")) {
                    while (true) {
                        try args.append(self.ctx.alloc, try self.parseExpr());

                        if (!self.accept(",")) break;
                    }
                }

                _ = try self.expect(")");

                return self.mkExpr(.{ .call = .{ .name = name, .args = try args.toOwnedSlice(self.ctx.alloc) } });
            }

            return self.mkExpr(.{ .ident = name });
        }

        if (self.accept("(")) {
            const expr = try self.parseExpr();

            _ = try self.expect(")");

            return expr;
        }

        return self.ctx.fail(tok, "expected an expression, got '{s}'", .{tok.text});
    }
};

fn assignOp(text: []const u8) ?AssignOp {
    if (std.mem.eql(u8, text, "=")) return .set;

    if (std.mem.eql(u8, text, "+=")) return .add;

    if (std.mem.eql(u8, text, "-=")) return .sub;

    if (std.mem.eql(u8, text, "*=")) return .mul;

    if (std.mem.eql(u8, text, "/=")) return .div;

    return null;
}

// ---------------------------------------------------------------------------
// Code generation
// ---------------------------------------------------------------------------

const SymbolKind = enum { constant, local, global };

const Symbol = struct {
    kind: SymbolKind,
    wat: []const u8 = "",
    typ: Type = .i32,
    value: i64 = 0,
};

const Builtin = struct {
    name: []const u8,
    params: []const Type,
    ret: Type,
};

const builtins = [_]Builtin{
    .{ .name = "cls", .params = &.{.i32}, .ret = .void },
    .{ .name = "pset", .params = &.{ .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "rect", .params = &.{ .i32, .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "circ", .params = &.{ .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "line", .params = &.{ .i32, .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "tri", .params = &.{ .i32, .i32, .i32, .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "blit", .params = &.{ .i32, .i32, .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "pal", .params = &.{ .i32, .i32 }, .ret = .void },
    .{ .name = "text", .params = &.{ .i32, .i32, .i32, .i32 }, .ret = .void },
    .{ .name = "btn", .params = &.{.i32}, .ret = .i32 },
    .{ .name = "btnp", .params = &.{.i32}, .ret = .i32 },
    .{ .name = "mx", .params = &.{}, .ret = .i32 },
    .{ .name = "my", .params = &.{}, .ret = .i32 },
    .{ .name = "mbtn", .params = &.{.i32}, .ret = .i32 },
};

const builtin_consts = [_]struct { name: []const u8, value: i64 }{
    .{ .name = "WIDTH", .value = 320 },
    .{ .name = "HEIGHT", .value = 180 },
    .{ .name = "LEFT", .value = 0 },
    .{ .name = "RIGHT", .value = 1 },
    .{ .name = "UP", .value = 2 },
    .{ .name = "DOWN", .value = 3 },
    .{ .name = "Z", .value = 4 },
    .{ .name = "X", .value = 5 },
};

fn builtin(name: []const u8) ?*const Builtin {
    for (&builtins) |*b| {
        if (std.mem.eql(u8, b.name, name)) return b;
    }

    return null;
}

fn builtinConst(name: []const u8) ?i64 {
    for (builtin_consts) |c| {
        if (std.mem.eql(u8, c.name, name)) return c.value;
    }

    return null;
}

fn wexMember(name: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, name, "wex.")) return null;

    return name[4..];
}

const Data = struct { offset: u32, bytes: []const u8 };

const GlobalDef = struct { name: []const u8, value: i64 };

const FuncCode = struct {
    decl: FuncDecl,
    locals: []const []const u8,
    instructions: []const []const u8,
};

const Compiled = struct { wat: []const u8, wasm: []const u8 };

const LoopLabels = struct { brk: []const u8, cont: []const u8 };

const Compiler = struct {
    ctx: *Ctx,
    consts: std.StringHashMap(i64),
    globals: std.StringHashMap(Symbol),
    funcs: std.StringHashMap(FuncDecl),
    externs: std.StringHashMap(FuncDecl),
    used_imports: std.StringHashMap(void),
    used_externs: std.StringHashMap(void),
    strings: std.StringHashMap(u32),
    data: std.ArrayList(Data) = .empty,
    next_data: u32 = 0,
    global_defs: std.ArrayList(GlobalDef) = .empty,
    func_blocks: std.ArrayList([]const u8) = .empty,
    func_codes: std.ArrayList(FuncCode) = .empty,
    scopes: std.ArrayList(std.StringHashMap(Symbol)) = .empty,
    locals: std.ArrayList([]const u8) = .empty,
    local_counter: u32 = 0,
    loops: std.ArrayList(LoopLabels) = .empty,
    label_counter: u32 = 0,
    current_ret: Type = .void,
    out: std.ArrayList([]const u8) = .empty,

    fn init(ctx: *Ctx) Compiler {
        const alloc = ctx.alloc;

        return .{
            .ctx = ctx,
            .consts = std.StringHashMap(i64).init(alloc),
            .globals = std.StringHashMap(Symbol).init(alloc),
            .funcs = std.StringHashMap(FuncDecl).init(alloc),
            .externs = std.StringHashMap(FuncDecl).init(alloc),
            .used_imports = std.StringHashMap(void).init(alloc),
            .used_externs = std.StringHashMap(void).init(alloc),
            .strings = std.StringHashMap(u32).init(alloc),
        };
    }

    fn fail(self: *Compiler, comptime fmt: []const u8, args: anytype) error{Compile} {
        return self.ctx.fail(null, fmt, args);
    }

    fn line(self: *Compiler, comptime fmt: []const u8, args: anytype) !void {
        const text = try std.fmt.allocPrint(self.ctx.alloc, fmt, args);

        try self.out.append(self.ctx.alloc, text);
    }

    fn resolve(self: *Compiler, name: []const u8) !Symbol {
        if (wexMember(name)) |member| {
            if (builtinConst(member)) |value| return .{ .kind = .constant, .typ = .i32, .value = value };

            return self.fail("unknown wex constant '{s}'", .{name});
        }

        var k = self.scopes.items.len;

        while (k > 0) {
            k -= 1;

            if (self.scopes.items[k].get(name)) |sym| return sym;
        }

        if (self.globals.get(name)) |sym| return sym;

        if (self.consts.get(name)) |value| return .{ .kind = .constant, .typ = .i32, .value = value };

        return self.fail("unknown name '{s}'", .{name});
    }

    fn declare(self: *Compiler, name: []const u8, sym: Symbol) !void {
        const scope = &self.scopes.items[self.scopes.items.len - 1];

        if (scope.contains(name)) return self.fail("'{s}' is already declared in this scope", .{name});

        try scope.put(name, sym);
    }

    fn pushScope(self: *Compiler) !void {
        try self.scopes.append(self.ctx.alloc, std.StringHashMap(Symbol).init(self.ctx.alloc));
    }

    fn popScope(self: *Compiler) void {
        _ = self.scopes.pop();
    }

    fn constEval(self: *Compiler, expr: *Expr) !i64 {
        return switch (expr.*) {
            .int => |v| v,
            .ident => |name| blk: {
                if (wexMember(name)) |member| {
                    if (builtinConst(member)) |v| break :blk v;

                    return self.fail("constant expression cannot use '{s}'", .{name});
                }

                if (self.consts.get(name)) |v| break :blk v;

                return self.fail("constant expression cannot use '{s}'", .{name});
            },
            .unary => |u| blk: {
                const v = try self.constEval(u.expr);

                break :blk switch (u.op) {
                    .neg => -v,
                    .not => if (v != 0) 0 else 1,
                };
            },
            .binary => |b| blk: {
                const a = try self.constEval(b.left);
                const c = try self.constEval(b.right);

                break :blk switch (b.op) {
                    .add => a + c,
                    .sub => a - c,
                    .mul => a * c,
                    .div => if (c == 0) return self.fail("division by zero in constant expression", .{}) else @divTrunc(a, c),
                    .mod => if (c == 0) return self.fail("division by zero in constant expression", .{}) else @rem(a, c),
                    .eq => if (a == c) 1 else 0,
                    .ne => if (a != c) 1 else 0,
                    .lt => if (a < c) 1 else 0,
                    .le => if (a <= c) 1 else 0,
                    .gt => if (a > c) 1 else 0,
                    .ge => if (a >= c) 1 else 0,
                    .and_ => if (a != 0 and c != 0) 1 else 0,
                    .or_ => if (a != 0 or c != 0) 1 else 0,
                };
            },
            else => self.fail("expected a constant expression", .{}),
        };
    }

    fn internString(self: *Compiler, bytes: []const u8) !u32 {
        if (self.strings.get(bytes)) |offset| return offset;

        const offset = self.next_data;

        try self.strings.put(bytes, offset);

        try self.data.append(self.ctx.alloc, .{ .offset = offset, .bytes = bytes });
        self.next_data += @intCast(bytes.len + 1);

        if (self.next_data > 65536) return self.fail("string data does not fit in the cart's 64 KiB memory", .{});

        return offset;
    }

    fn exprType(self: *Compiler, expr: *Expr) !Type {
        return switch (expr.*) {
            .int, .str, .unary, .binary => .i32,
            .ident => |name| (try self.resolve(name)).typ,
            .call => |call| blk: {
                if (wexMember(call.name)) |member| {
                    if (builtin(member)) |b| break :blk b.ret;

                    return self.fail("unknown wex function '{s}'", .{call.name});
                }

                if (self.funcs.get(call.name)) |decl| break :blk decl.ret;

                if (self.externs.get(call.name)) |decl| break :blk decl.ret;

                return self.fail("unknown function '{s}'", .{call.name});
            },
        };
    }

    fn requireI32(self: *Compiler, expr: *Expr, what: []const u8) !void {
        if (try self.exprType(expr) == .void) {
            return self.fail("{s} cannot be void", .{what});
        }
    }

    fn checkCall(self: *Compiler, call: anytype) !void {
        if (wexMember(call.name)) |member| {
            if (builtin(member)) |b| {
                if (b.params.len != call.args.len) {
                    return self.fail("{s} expects {d} argument(s), got {d}", .{ call.name, b.params.len, call.args.len });
                }

                try self.used_imports.put(member, {});

                return;
            }

            return self.fail("unknown wex function '{s}'", .{call.name});
        }

        if (self.funcs.get(call.name)) |decl| {
            if (decl.params.len != call.args.len) {
                return self.fail("{s} expects {d} argument(s), got {d}", .{ call.name, decl.params.len, call.args.len });
            }

            return;
        }

        if (self.externs.get(call.name)) |decl| {
            if (decl.params.len != call.args.len) {
                return self.fail("{s} expects {d} argument(s), got {d}", .{ call.name, decl.params.len, call.args.len });
            }

            try self.used_externs.put(call.name, {});

            return;
        }

        return self.fail("unknown function '{s}'", .{call.name});
    }

    fn emitGet(self: *Compiler, sym: Symbol) !void {
        switch (sym.kind) {
            .constant => try self.line("i32.const {d}", .{sym.value}),
            .local => try self.line("local.get {s}", .{sym.wat}),
            .global => try self.line("global.get {s}", .{sym.wat}),
        }
    }

    fn emitSet(self: *Compiler, sym: Symbol) !void {
        switch (sym.kind) {
            .local => try self.line("local.set {s}", .{sym.wat}),
            .global => try self.line("global.set {s}", .{sym.wat}),
            .constant => unreachable,
        }
    }

    fn emitExpr(self: *Compiler, expr: *Expr) !void {
        switch (expr.*) {
            .int => |v| try self.line("i32.const {d}", .{v}),
            .str => |bytes| try self.line("i32.const {d}", .{try self.internString(bytes)}),
            .ident => |name| try self.emitGet(try self.resolve(name)),
            .unary => |u| {
                switch (u.op) {
                    .neg => {
                        try self.requireI32(u.expr, "unary '-' operand");
                        try self.line("i32.const 0", .{});
                        try self.emitExpr(u.expr);
                        try self.line("i32.sub", .{});
                    },
                    .not => {
                        try self.requireI32(u.expr, "unary '!' operand");
                        try self.emitExpr(u.expr);
                        try self.line("i32.eqz", .{});
                    },
                }
            },
            .binary => |b| {
                try self.requireI32(b.left, "left operand");
                try self.requireI32(b.right, "right operand");

                if (b.op == .and_ or b.op == .or_) {
                    try self.emitExpr(b.left);
                    try self.line("if (result i32)", .{});

                    if (b.op == .and_) {
                        try self.emitExpr(b.right);
                        try self.line("i32.eqz", .{});
                        try self.line("i32.eqz", .{});
                    } else {
                        try self.line("i32.const 1", .{});
                    }

                    try self.line("else", .{});

                    if (b.op == .and_) {
                        try self.line("i32.const 0", .{});
                    } else {
                        try self.emitExpr(b.right);
                        try self.line("i32.eqz", .{});
                        try self.line("i32.eqz", .{});
                    }

                    try self.line("end", .{});

                    return;
                }

                try self.emitExpr(b.left);
                try self.emitExpr(b.right);
                try self.line("{s}", .{binOpWat(b.op)});
            },
            .call => |call| {
                try self.checkCall(call);

                for (call.args) |arg| {
                    try self.requireI32(arg, "call argument");
                    try self.emitExpr(arg);
                }

                if (wexMember(call.name)) |member| {
                    try self.line("call $imp_{s}", .{member});
                } else if (self.externs.contains(call.name)) {
                    try self.line("call $ext_{s}", .{call.name});
                } else {
                    try self.line("call $fn_{s}", .{call.name});
                }
            },
        }
    }

    fn emitBlock(self: *Compiler, block: Block, scoped: bool) !void {
        if (scoped) try self.pushScope();

        for (block) |stmt| try self.emitStmt(stmt);

        if (scoped) self.popScope();
    }

    fn emitStmt(self: *Compiler, stmt: *Stmt) Error!void {
        switch (stmt.*) {
            .var_decl => |v| {
                const wat = try std.fmt.allocPrint(self.ctx.alloc, "$loc{d}", .{self.local_counter});

                self.local_counter += 1;

                try self.locals.append(self.ctx.alloc, wat);

                try self.declare(v.name, .{ .kind = .local, .wat = wat, .typ = .i32 });

                if (v.init) |initializer| {
                    if (try self.exprType(initializer) == .void) return self.fail("cannot assign void to '{s}'", .{v.name});

                    try self.emitExpr(initializer);
                } else {
                    try self.line("i32.const 0", .{});
                }

                try self.line("local.set {s}", .{wat});
            },
            .assign => |a| {
                const sym = try self.resolve(a.target);

                if (sym.kind == .constant) return self.fail("cannot assign to constant '{s}'", .{a.target});

                if (try self.exprType(a.value) == .void) return self.fail("cannot assign void to '{s}'", .{a.target});

                if (a.op == .set) {
                    try self.emitExpr(a.value);
                } else {
                    try self.emitGet(sym);
                    try self.emitExpr(a.value);
                    try self.line("{s}", .{switch (a.op) {
                        .add => "i32.add",
                        .sub => "i32.sub",
                        .mul => "i32.mul",
                        .div => "i32.div_s",
                        .set => unreachable,
                    }});
                }

                try self.emitSet(sym);
            },
            .expr => |expr| {
                const typ = try self.exprType(expr);

                try self.emitExpr(expr);

                if (typ != .void) try self.line("drop", .{});
            },
            .if_ => |v| {
                try self.requireI32(v.cond, "if condition");
                try self.emitExpr(v.cond);
                try self.line("if", .{});
                try self.emitBlock(v.then_block, true);

                if (v.else_stmt) |else_stmt| {
                    try self.line("else", .{});
                    try self.emitStmt(else_stmt);
                }

                try self.line("end", .{});
            },
            .while_ => |v| {
                self.label_counter += 1;

                const n = self.label_counter;
                const brk = try std.fmt.allocPrint(self.ctx.alloc, "$brk{d}", .{n});
                const cont = try std.fmt.allocPrint(self.ctx.alloc, "$lp{d}", .{n});

                try self.requireI32(v.cond, "while condition");
                try self.line("block {s}", .{brk});
                try self.line("loop {s}", .{cont});
                try self.emitExpr(v.cond);
                try self.line("i32.eqz", .{});
                try self.line("br_if {s}", .{brk});

                try self.loops.append(self.ctx.alloc, .{ .brk = brk, .cont = cont });

                try self.emitBlock(v.body, true);

                _ = self.loops.pop();

                try self.line("br {s}", .{cont});
                try self.line("end", .{});
                try self.line("end", .{});
            },
            .return_ => |value| {
                if (self.current_ret == .void) {
                    if (value != null) return self.fail("void function cannot return a value", .{});
                } else {
                    const v = value orelse return self.fail("function must return a value", .{});

                    try self.requireI32(v, "return value");
                    try self.emitExpr(v);
                }

                try self.line("return", .{});
            },
            .break_ => {
                if (self.loops.items.len == 0) return self.fail("break outside a loop", .{});

                try self.line("br {s}", .{self.loops.items[self.loops.items.len - 1].brk});
            },
            .continue_ => {
                if (self.loops.items.len == 0) return self.fail("continue outside a loop", .{});

                try self.line("br {s}", .{self.loops.items[self.loops.items.len - 1].cont});
            },
            .block => |block| try self.emitBlock(block, true),
            .nop => {},
        }
    }

    fn emitFunction(self: *Compiler, decl: FuncDecl) !void {
        self.current_ret = decl.ret;

        self.locals.clearRetainingCapacity();

        self.local_counter = 0;

        self.loops.clearRetainingCapacity();
        self.scopes.clearRetainingCapacity();
        self.out.clearRetainingCapacity();

        try self.pushScope();

        for (decl.params, 0..) |param, idx| {
            const wat = try std.fmt.allocPrint(self.ctx.alloc, "$p{d}", .{idx});

            try self.declare(param.name, .{ .kind = .local, .wat = wat, .typ = .i32 });
        }

        try self.emitBlock(decl.body.?, true);

        if (decl.ret != .void) try self.line("unreachable", .{});

        var text: std.ArrayList(u8) = .empty;

        try appendFmt(&text, self.ctx.alloc, "  (func $fn_{s}", .{decl.name});

        if (decl.exported) try appendFmt(&text, self.ctx.alloc, " (export \"{s}\")", .{decl.name});

        for (decl.params, 0..) |_, idx| try appendFmt(&text, self.ctx.alloc, " (param $p{d} i32)", .{idx});

        if (decl.ret != .void) try text.appendSlice(self.ctx.alloc, " (result i32)");

        for (self.locals.items) |wat| try appendFmt(&text, self.ctx.alloc, " (local {s} i32)", .{wat});

        try text.append(self.ctx.alloc, '\n');

        for (self.out.items) |instruction| {
            try text.appendSlice(self.ctx.alloc, "    ");
            try text.appendSlice(self.ctx.alloc, instruction);
            try text.append(self.ctx.alloc, '\n');
        }

        try text.appendSlice(self.ctx.alloc, "  )\n");
        try self.func_blocks.append(self.ctx.alloc, try text.toOwnedSlice(self.ctx.alloc));
        try self.func_codes.append(self.ctx.alloc, .{
            .decl = decl,
            .locals = try self.ctx.alloc.dupe([]const u8, self.locals.items),
            .instructions = try self.ctx.alloc.dupe([]const u8, self.out.items),
        });
    }

    fn compile(self: *Compiler, program: Program) ![]const u8 {
        // Constants first, in source order.
        for (program) |*item| {
            switch (item.*) {
                .const_decl => |c| {
                    if (self.consts.contains(c.name)) return self.fail("constant '{s}' is already declared", .{c.name});

                    try self.consts.put(c.name, try self.constEval(c.expr));
                },
                else => {},
            }
        }

        // Register functions and externs before generating bodies.
        for (program) |*item| {
            switch (item.*) {
                .func => |f| {
                    if (self.funcs.contains(f.name) or self.externs.contains(f.name)) return self.fail("function '{s}' is already declared", .{f.name});

                    if (f.extern_) {
                        try self.externs.put(f.name, f);
                    } else {
                        try self.funcs.put(f.name, f);
                    }
                },
                else => {},
            }
        }

        // Globals.
        for (program) |*item| {
            switch (item.*) {
                .global => |g| {
                    if (self.globals.contains(g.name) or self.consts.contains(g.name)) return self.fail("global '{s}' is already declared", .{g.name});

                    const value: i64 = if (g.init) |initializer| try self.constEval(initializer) else 0;
                    const wat = try std.fmt.allocPrint(self.ctx.alloc, "$gl_{s}", .{g.name});

                    try self.globals.put(g.name, .{ .kind = .global, .wat = wat, .typ = .i32 });
                    try self.global_defs.append(self.ctx.alloc, .{ .name = g.name, .value = value });
                },
                else => {},
            }
        }

        // Function bodies; this also collects data and used imports.
        for (program) |*item| {
            switch (item.*) {
                .func => |f| if (!f.extern_) try self.emitFunction(f),
                else => {},
            }
        }

        var module: std.ArrayList(u8) = .empty;

        try module.appendSlice(self.ctx.alloc, "(module\n");

        for (builtins) |b| {
            if (!self.used_imports.contains(b.name)) continue;

            try appendFmt(&module, self.ctx.alloc, "  (import \"env\" \"{s}\" (func $imp_{s}", .{ b.name, b.name });

            for (b.params) |_| try module.appendSlice(self.ctx.alloc, " (param i32)");

            if (b.ret != .void) try module.appendSlice(self.ctx.alloc, " (result i32)");

            try module.appendSlice(self.ctx.alloc, "))\n");
        }

        for (program) |*item| {
            switch (item.*) {
                .func => |f| {
                    if (!f.extern_ or !self.used_externs.contains(f.name)) continue;

                    try appendFmt(&module, self.ctx.alloc, "  (import \"env\" \"{s}\" (func $ext_{s}", .{ f.name, f.name });

                    for (f.params) |_| try module.appendSlice(self.ctx.alloc, " (param i32)");

                    if (f.ret != .void) try module.appendSlice(self.ctx.alloc, " (result i32)");

                    try module.appendSlice(self.ctx.alloc, "))\n");
                },
                else => {},
            }
        }

        if (self.data.items.len > 0) try module.appendSlice(self.ctx.alloc, "  (memory 1)\n");

        for (self.global_defs.items) |g| try appendFmt(&module, self.ctx.alloc, "  (global $gl_{s} (mut i32) (i32.const {d}))\n", .{ g.name, g.value });

        for (self.data.items) |d| {
            try appendFmt(&module, self.ctx.alloc, "  (data (i32.const {d}) ", .{d.offset});
            try appendWatStringZ(&module, self.ctx.alloc, d.bytes);
            try module.appendSlice(self.ctx.alloc, ")\n");
        }

        for (self.func_blocks.items) |block| try module.appendSlice(self.ctx.alloc, block);

        try module.appendSlice(self.ctx.alloc, ")\n");

        return module.toOwnedSlice(self.ctx.alloc);
    }

    fn encodeInstr(
        self: *Compiler,
        out: *std.ArrayList(u8),
        line_text: []const u8,
        labels: *std.ArrayList(?[]const u8),
        locals: *std.StringHashMap(u32),
        funcs: *std.StringHashMap(u32),
        globals: *std.StringHashMap(u32),
    ) !void {
        const alloc = self.ctx.alloc;

        var it = std.mem.tokenizeScalar(u8, line_text, ' ');

        const op = it.next() orelse return;

        if (std.mem.eql(u8, op, "i32.const")) {
            const arg = it.next() orelse return self.fail("missing i32.const value", .{});
            const value = std.fmt.parseInt(i64, arg, 0) catch return self.fail("bad integer '{s}'", .{arg});
            const value32 = std.math.cast(i32, value) orelse return self.fail("integer '{s}' does not fit in i32", .{arg});

            try out.append(alloc, 0x41);
            try appendI32Leb(out, alloc, value32);

            return;
        }

        if (std.mem.eql(u8, op, "local.get") or std.mem.eql(u8, op, "local.set")) {
            const name = it.next() orelse return self.fail("missing local name", .{});
            const idx = locals.get(name) orelse return self.fail("unknown local '{s}'", .{name});

            try out.append(alloc, if (std.mem.eql(u8, op, "local.get")) 0x20 else 0x21);
            try appendU32Leb(out, alloc, idx);

            return;
        }

        if (std.mem.eql(u8, op, "global.get") or std.mem.eql(u8, op, "global.set")) {
            const name = it.next() orelse return self.fail("missing global name", .{});
            const idx = globals.get(name) orelse return self.fail("unknown global '{s}'", .{name});

            try out.append(alloc, if (std.mem.eql(u8, op, "global.get")) 0x23 else 0x24);
            try appendU32Leb(out, alloc, idx);

            return;
        }

        if (std.mem.eql(u8, op, "call")) {
            const name = it.next() orelse return self.fail("missing function name", .{});
            const idx = funcs.get(name) orelse return self.fail("unknown function '{s}'", .{name});

            try out.append(alloc, 0x10);
            try appendU32Leb(out, alloc, idx);

            return;
        }

        if (std.mem.eql(u8, op, "block") or std.mem.eql(u8, op, "loop")) {
            const name = it.next() orelse return self.fail("missing label name", .{});

            try out.append(alloc, if (std.mem.eql(u8, op, "block")) 0x02 else 0x03);
            try out.append(alloc, 0x40);
            try labels.append(alloc, name);

            return;
        }

        if (std.mem.eql(u8, op, "if")) {
            var block_type: u8 = 0x40;

            if (it.next()) |tok| {
                if (std.mem.startsWith(u8, tok, "(result")) block_type = 0x7F;
            }

            try out.append(alloc, 0x04);
            try out.append(alloc, block_type);
            try labels.append(alloc, null);

            return;
        }

        if (std.mem.eql(u8, op, "else")) {
            try out.append(alloc, 0x05);

            return;
        }

        if (std.mem.eql(u8, op, "end")) {
            try out.append(alloc, 0x0B);

            _ = labels.pop();

            return;
        }

        if (std.mem.eql(u8, op, "br") or std.mem.eql(u8, op, "br_if")) {
            const name = it.next() orelse return self.fail("missing branch label", .{});
            const depth = labelDepth(labels.items, name) orelse return self.fail("unknown label '{s}'", .{name});

            try out.append(alloc, if (std.mem.eql(u8, op, "br")) 0x0C else 0x0D);
            try appendU32Leb(out, alloc, depth);

            return;
        }

        if (simpleOp(op)) |code| {
            try out.append(alloc, code);

            return;
        }

        return self.fail("cannot encode WAT instruction '{s}'", .{op});
    }

    fn encodeWasm(self: *Compiler, program: Program) ![]const u8 {
        const alloc = self.ctx.alloc;

        const ImportFunc = struct {
            name: []const u8,
            params: u32,
            ret: Type,
            wat: []const u8,
        };

        var imports: std.ArrayList(ImportFunc) = .empty;

        for (builtins) |b| {
            if (!self.used_imports.contains(b.name)) continue;

            try imports.append(alloc, .{
                .name = b.name,
                .params = @intCast(b.params.len),
                .ret = b.ret,
                .wat = try std.fmt.allocPrint(alloc, "$imp_{s}", .{b.name}),
            });
        }

        for (program) |*item| {
            switch (item.*) {
                .func => |f| {
                    if (!f.extern_ or !self.used_externs.contains(f.name)) continue;

                    try imports.append(alloc, .{
                        .name = f.name,
                        .params = @intCast(f.params.len),
                        .ret = f.ret,
                        .wat = try std.fmt.allocPrint(alloc, "$ext_{s}", .{f.name}),
                    });
                },
                else => {},
            }
        }

        const defined = self.func_codes.items;

        var func_index = std.StringHashMap(u32).init(alloc);

        for (imports.items, 0..) |imp, idx| try func_index.put(imp.wat, @intCast(idx));

        for (defined, 0..) |fc, idx| {
            const wat = try std.fmt.allocPrint(alloc, "$fn_{s}", .{fc.decl.name});

            try func_index.put(wat, @intCast(imports.items.len + idx));
        }

        var global_index = std.StringHashMap(u32).init(alloc);

        for (self.global_defs.items, 0..) |g, idx| {
            const wat = try std.fmt.allocPrint(alloc, "$gl_{s}", .{g.name});

            try global_index.put(wat, @intCast(idx));
        }

        const Sig = struct { params: u32, ret: Type };

        var sigs: std.ArrayList(Sig) = .empty;

        for (imports.items) |imp| try sigs.append(alloc, .{ .params = imp.params, .ret = imp.ret });

        for (defined) |fc| try sigs.append(alloc, .{ .params = @intCast(fc.decl.params.len), .ret = fc.decl.ret });

        var module: std.ArrayList(u8) = .empty;

        try module.appendSlice(alloc, "\x00asm\x01\x00\x00\x00");

        // Type section.
        if (sigs.items.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(sigs.items.len));

            for (sigs.items) |sig| {
                try payload.append(alloc, 0x60);
                try appendU32Leb(&payload, alloc, sig.params);

                var i: u32 = 0;

                while (i < sig.params) : (i += 1) try payload.append(alloc, 0x7F);

                if (sig.ret == .void) {
                    try appendU32Leb(&payload, alloc, 0);
                } else {
                    try appendU32Leb(&payload, alloc, 1);
                    try payload.append(alloc, 0x7F);
                }
            }

            try appendSection(&module, alloc, 1, payload.items);
        }

        // Import section.
        if (imports.items.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(imports.items.len));

            for (imports.items, 0..) |imp, idx| {
                try appendName(&payload, alloc, "env");
                try appendName(&payload, alloc, imp.name);
                try payload.append(alloc, 0x00); // function
                try appendU32Leb(&payload, alloc, @intCast(idx));
            }

            try appendSection(&module, alloc, 2, payload.items);
        }

        // Function section.
        if (defined.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(defined.len));

            for (defined, 0..) |_, idx| {
                try appendU32Leb(&payload, alloc, @intCast(imports.items.len + idx));
            }

            try appendSection(&module, alloc, 3, payload.items);
        }

        // Memory section.
        if (self.data.items.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, 1);
            try payload.append(alloc, 0x00); // min only
            try appendU32Leb(&payload, alloc, 1);
            try appendSection(&module, alloc, 5, payload.items);
        }

        // Global section.
        if (self.global_defs.items.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(self.global_defs.items.len));

            for (self.global_defs.items) |g| {
                try payload.append(alloc, 0x7F); // i32
                try payload.append(alloc, 0x01); // mutable
                try payload.append(alloc, 0x41); // i32.const

                const value32 = std.math.cast(i32, g.value) orelse return self.fail("global '{s}' does not fit in i32", .{g.name});

                try appendI32Leb(&payload, alloc, value32);
                try payload.append(alloc, 0x0B);
            }

            try appendSection(&module, alloc, 6, payload.items);
        }

        // Export section.
        var export_count: u32 = 0;

        for (defined) |fc| {
            if (fc.decl.exported) export_count += 1;
        }

        if (export_count > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, export_count);

            for (defined, 0..) |fc, idx| {
                if (!fc.decl.exported) continue;

                try appendName(&payload, alloc, fc.decl.name);
                try payload.append(alloc, 0x00); // function
                try appendU32Leb(&payload, alloc, @intCast(imports.items.len + idx));
            }

            try appendSection(&module, alloc, 7, payload.items);
        }

        // Code section.
        if (defined.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(defined.len));

            for (defined) |fc| {
                var body: std.ArrayList(u8) = .empty;

                if (fc.locals.len > 0) {
                    try appendU32Leb(&body, alloc, 1); // one local group
                    try appendU32Leb(&body, alloc, @intCast(fc.locals.len));
                    try body.append(alloc, 0x7F);
                } else {
                    try appendU32Leb(&body, alloc, 0);
                }

                var locals = std.StringHashMap(u32).init(alloc);

                for (fc.decl.params, 0..) |_, idx| {
                    const wat = try std.fmt.allocPrint(alloc, "$p{d}", .{idx});

                    try locals.put(wat, @intCast(idx));
                }

                for (fc.locals, 0..) |wat, idx| {
                    try locals.put(wat, @intCast(fc.decl.params.len + idx));
                }

                var labels: std.ArrayList(?[]const u8) = .empty;

                for (fc.instructions) |instruction| {
                    try self.encodeInstr(&body, instruction, &labels, &locals, &func_index, &global_index);
                }

                try body.append(alloc, 0x0B); // end

                try appendU32Leb(&payload, alloc, @intCast(body.items.len));
                try payload.appendSlice(alloc, body.items);
            }

            try appendSection(&module, alloc, 10, payload.items);
        }

        // Data section.
        if (self.data.items.len > 0) {
            var payload: std.ArrayList(u8) = .empty;

            try appendU32Leb(&payload, alloc, @intCast(self.data.items.len));

            for (self.data.items) |d| {
                try payload.append(alloc, 0x00); // active, memory 0
                try payload.append(alloc, 0x41); // i32.const
                try appendI32Leb(&payload, alloc, @intCast(d.offset));
                try payload.append(alloc, 0x0B);
                try appendU32Leb(&payload, alloc, @intCast(d.bytes.len + 1));
                try payload.appendSlice(alloc, d.bytes);
                try payload.append(alloc, 0);
            }

            try appendSection(&module, alloc, 11, payload.items);
        }

        return module.toOwnedSlice(alloc);
    }
};

fn binOpWat(op: BinOp) []const u8 {
    return switch (op) {
        .add => "i32.add",
        .sub => "i32.sub",
        .mul => "i32.mul",
        .div => "i32.div_s",
        .mod => "i32.rem_s",
        .eq => "i32.eq",
        .ne => "i32.ne",
        .lt => "i32.lt_s",
        .le => "i32.le_s",
        .gt => "i32.gt_s",
        .ge => "i32.ge_s",
        .and_, .or_ => unreachable,
    };
}

const SimpleOp = struct { name: []const u8, code: u8 };

const simple_ops = [_]SimpleOp{
    .{ .name = "unreachable", .code = 0x00 },
    .{ .name = "return", .code = 0x0F },
    .{ .name = "drop", .code = 0x1A },
    .{ .name = "i32.eqz", .code = 0x45 },
    .{ .name = "i32.eq", .code = 0x46 },
    .{ .name = "i32.ne", .code = 0x47 },
    .{ .name = "i32.lt_s", .code = 0x48 },
    .{ .name = "i32.gt_s", .code = 0x4A },
    .{ .name = "i32.le_s", .code = 0x4C },
    .{ .name = "i32.ge_s", .code = 0x4E },
    .{ .name = "i32.add", .code = 0x6A },
    .{ .name = "i32.sub", .code = 0x6B },
    .{ .name = "i32.mul", .code = 0x6C },
    .{ .name = "i32.div_s", .code = 0x6D },
    .{ .name = "i32.rem_s", .code = 0x6F },
};

fn simpleOp(name: []const u8) ?u8 {
    for (simple_ops) |op| {
        if (std.mem.eql(u8, op.name, name)) return op.code;
    }

    return null;
}

fn labelDepth(labels: []const ?[]const u8, name: []const u8) ?u32 {
    var depth: u32 = 0;
    var i = labels.len;

    while (i > 0) {
        i -= 1;

        if (labels[i]) |label| {
            if (std.mem.eql(u8, label, name)) return depth;
        }

        depth += 1;
    }

    return null;
}

fn appendU32Leb(list: *std.ArrayList(u8), alloc: Allocator, value: u32) !void {
    var v = value;

    while (true) {
        var byte: u8 = @intCast(v & 0x7F);

        v >>= 7;

        if (v != 0) byte |= 0x80;

        try list.append(alloc, byte);

        if (v == 0) break;
    }
}

fn appendI32Leb(list: *std.ArrayList(u8), alloc: Allocator, value: i32) !void {
    var v = value;

    while (true) {
        const byte: u8 = @intCast(@as(u32, @bitCast(v)) & 0x7F);

        v >>= 7;

        const done = (v == 0 and (byte & 0x40) == 0) or (v == -1 and (byte & 0x40) != 0);

        try list.append(alloc, if (done) byte else byte | 0x80);

        if (done) break;
    }
}

fn appendName(list: *std.ArrayList(u8), alloc: Allocator, name: []const u8) !void {
    try appendU32Leb(list, alloc, @intCast(name.len));
    try list.appendSlice(alloc, name);
}

fn appendSection(module: *std.ArrayList(u8), alloc: Allocator, id: u8, payload: []const u8) !void {
    try module.append(alloc, id);
    try appendU32Leb(module, alloc, @intCast(payload.len));
    try module.appendSlice(alloc, payload);
}

fn appendFmt(list: *std.ArrayList(u8), alloc: Allocator, comptime fmt: []const u8, args: anytype) !void {
    const text = try std.fmt.allocPrint(alloc, fmt, args);

    try list.appendSlice(alloc, text);
}

fn appendWatStringZ(list: *std.ArrayList(u8), alloc: Allocator, data: []const u8) !void {
    const hex = "0123456789abcdef";

    try list.append(alloc, '"');

    for (data) |b| {
        if (b >= 32 and b < 127 and b != '"' and b != '\\') {
            try list.append(alloc, b);
        } else {
            try list.append(alloc, '\\');
            try list.append(alloc, hex[b >> 4]);
            try list.append(alloc, hex[b & 15]);
        }
    }

    try list.appendSlice(alloc, "\\00\"");
}

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------

const Command = enum { compile, check, builtins, init };

const Options = struct {
    command: Command = .compile,
    input: []const u8 = "",
    output: ?[]const u8 = null,
    wat: ?[]const u8 = null,
    print_wat: bool = false,
};

const starter_cart =
    \\// A basic wex cart.
    \\
    \\var x: i32 = wex.WIDTH / 2;
    \\var y: i32 = wex.HEIGHT / 2;
    \\
    \\export fn boot() void {
    \\    wex.pal(0, 0x101820);
    \\    wex.pal(10, 0x5FC9F8);
    \\    wex.pal(12, 0xF4F4F4);
    \\}
    \\
    \\export fn update() void {
    \\    wex.cls(0);
    \\
    \\    if (wex.btn(wex.LEFT) != 0) { x -= 2; }
    \\    if (wex.btn(wex.RIGHT) != 0) { x += 2; }
    \\    if (wex.btn(wex.UP) != 0) { y -= 2; }
    \\    if (wex.btn(wex.DOWN) != 0) { y += 2; }
    \\
    \\    if (x < 6) { x = 6; }
    \\    if (x > wex.WIDTH - 6) { x = wex.WIDTH - 6; }
    \\    if (y < 22) { y = 22; }
    \\    if (y > wex.HEIGHT - 6) { y = wex.HEIGHT - 6; }
    \\
    \\    wex.circ(x, y, 5, 10);
    \\    wex.text("HELLO WEX", 4, 4, 12);
    \\}
    \\
;

fn usage() void {
    std.debug.print(
        \\usage: wig input.wig [-o output.wasm] [--wat output.wat] [--print-wat]
        \\       wig check input.wig
        \\       wig builtins
        \\       wig init name
        \\
        \\Compile a Wig source file to WebAssembly. `check` parses and compiles
        \\without writing a file; `builtins` prints the wex API; `init` creates
        \\name.wig with a starter cart.
        \\
    , .{});
}

fn parseArgs(ctx: *Ctx, args: []const [:0]const u8) !Options {
    if (args.len < 2) {
        usage();

        return error.Usage;
    }

    if (std.mem.eql(u8, args[1], "builtins")) {
        if (args.len != 2) return ctx.fail(null, "builtins takes no arguments", .{});

        return .{ .command = .builtins };
    }

    if (std.mem.eql(u8, args[1], "init")) {
        if (args.len < 3) return ctx.fail(null, "init expects a name", .{});

        if (args.len > 3) return ctx.fail(null, "init takes one name", .{});

        return .{ .command = .init, .input = args[2] };
    }

    if (std.mem.eql(u8, args[1], "check")) {
        if (args.len < 3) return ctx.fail(null, "check expects an input file", .{});

        if (args.len > 3) return ctx.fail(null, "check takes one input file", .{});

        return .{ .command = .check, .input = args[2] };
    }

    if (std.mem.eql(u8, args[1], "-h") or std.mem.eql(u8, args[1], "--help")) {
        usage();

        return error.Usage;
    }

    var opts: Options = .{ .input = args[1] };
    var i: usize = 2;

    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            i += 1;

            if (i >= args.len) return ctx.fail(null, "missing value for {s}", .{arg});

            opts.output = args[i];
        } else if (std.mem.eql(u8, arg, "--wat")) {
            i += 1;

            if (i >= args.len) return ctx.fail(null, "missing value for --wat", .{});

            opts.wat = args[i];
        } else if (std.mem.eql(u8, arg, "--print-wat")) {
            opts.print_wat = true;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            usage();

            return error.Usage;
        } else {
            return ctx.fail(null, "unknown argument '{s}'", .{arg});
        }
    }

    return opts;
}

fn compileSource(ctx: *Ctx, src: []const u8) !Compiled {
    var lexer = Lexer{ .ctx = ctx, .src = src };

    const tokens = try lexer.tokenize();

    var parser = Parser{ .ctx = ctx, .toks = tokens };

    const program = try parser.parseProgram();

    var compiler = Compiler.init(ctx);

    const wat = try compiler.compile(program);
    const wasm = try compiler.encodeWasm(program);

    return .{ .wat = wat, .wasm = wasm };
}

fn printBuiltins(alloc: Allocator, io: std.Io) !void {
    var out: std.ArrayList(u8) = .empty;

    for (builtin_consts) |c| {
        try appendFmt(&out, alloc, "wex.{s} = {d}\n", .{ c.name, c.value });
    }

    for (builtins) |b| {
        try appendFmt(&out, alloc, "wex.{s}(", .{b.name});

        for (b.params, 0..) |_, idx| {
            if (idx > 0) try out.appendSlice(alloc, ", ");

            try out.appendSlice(alloc, "i32");
        }

        try out.appendSlice(alloc, if (b.ret == .void) ") void\n" else ") i32\n");
    }

    try std.Io.File.stdout().writeStreamingAll(io, out.items);
}

fn run(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);

    var ctx = Ctx{ .alloc = alloc, .path = if (args.len > 1) args[1] else "wig" };

    const opts = parseArgs(&ctx, args) catch |err| switch (err) {
        error.Usage => return,
        else => return err,
    };

    if (opts.command == .init) {
        const path = if (std.mem.endsWith(u8, opts.input, ".wig"))
            opts.input
        else
            try std.fmt.allocPrint(alloc, "{s}.wig", .{opts.input});

        const file = std.Io.Dir.cwd().createFile(io, path, .{ .exclusive = true }) catch |err| {
            std.debug.print("wig: {s}: {s}\n", .{ path, @errorName(err) });
            return error.InitFailed;
        };
        defer file.close(io);
        try file.writeStreamingAll(io, starter_cart);
        std.debug.print("created {s}\n", .{path});
        return;
    }

    if (opts.command == .builtins) {
        try printBuiltins(alloc, io);

        return;
    }

    if (opts.input.len != 0) ctx.path = opts.input;

    const src = std.Io.Dir.cwd().readFileAlloc(io, opts.input, alloc, .limited(8 * 1024 * 1024)) catch |err| {
        std.debug.print("wig: {s}: {s}\n", .{ opts.input, @errorName(err) });

        return err;
    };

    const compiled = try compileSource(&ctx, src);

    if (opts.command == .check) return;

    const output: []const u8 = opts.output orelse blk: {
        const stem = if (std.mem.endsWith(u8, opts.input, ".wig")) opts.input[0 .. opts.input.len - 4] else opts.input;

        break :blk try std.fmt.allocPrint(alloc, "{s}.wasm", .{stem});
    };

    if (opts.wat) |wat_path| {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = wat_path, .data = compiled.wat });
    }

    if (opts.print_wat) std.debug.print("{s}", .{compiled.wat});

    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = output, .data = compiled.wasm });
}

pub fn main(init: std.process.Init) void {
    run(init) catch |err| switch (err) {
        error.Usage => std.process.exit(0),
        error.Compile => std.process.exit(1),
        error.InitFailed => std.process.exit(1),
        else => {
            std.debug.print("wig: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        },
    };
}
