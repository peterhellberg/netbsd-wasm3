#!/usr/bin/env python3
"""wig - compile the Wig language to WebAssembly via WAT.

Wig is a deliberately small Zig-like language for wex carts. It is not a
general purpose compiler: it has i32 values, functions, globals, locals,
if/while and the usual integer operators. The wex host API is available
without declarations.

Usage: wig input.wig [-o output.wasm] [--wat output.wat] [--print-wat]
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from typing import Optional


class CompileError(Exception):
    pass


# ---------------------------------------------------------------------------
# Lexer
# ---------------------------------------------------------------------------


@dataclass
class Token:
    kind: str
    text: str
    line: int
    col: int
    value: object = None


SYMBOLS2 = ("==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=")
SYMBOLS1 = "(){}:;,=+-*/%<>!"


def decode_string(src: str, start: int, line: int, col: int) -> tuple[bytes, int]:
    i = start + 1
    buf = bytearray()
    while i < len(src):
        c = src[i]
        if c == '"':
            return bytes(buf), i + 1
        if c == "\n":
            raise CompileError(f"{line}:{col}: unterminated string")
        if c == "\\":
            i += 1
            if i >= len(src):
                break
            e = src[i]
            if e == "n":
                buf.append(10)
            elif e == "t":
                buf.append(9)
            elif e == "r":
                buf.append(13)
            elif e == "0":
                buf.append(0)
            elif e == "\\":
                buf.append(92)
            elif e == '"':
                buf.append(34)
            elif e == "x":
                if i + 2 >= len(src):
                    raise CompileError(f"{line}:{col}: bad hex escape")
                try:
                    buf.append(int(src[i + 1 : i + 3], 16))
                except ValueError:
                    raise CompileError(f"{line}:{col}: bad hex escape") from None
                i += 2
            else:
                raise CompileError(f"{line}:{col}: unknown escape \\{e}")
            i += 1
            continue
        buf.extend(c.encode("utf-8"))
        i += 1
    raise CompileError(f"{line}:{col}: unterminated string")


def tokenize(src: str) -> list[Token]:
    tokens: list[Token] = []
    i = 0
    line = 1
    col = 1
    n = len(src)

    while i < n:
        c = src[i]

        if c in " \t\r":
            i += 1
            col += 1
            continue
        if c == "\n":
            i += 1
            line += 1
            col = 1
            continue
        if c == "/" and i + 1 < n and src[i + 1] == "/":
            while i < n and src[i] != "\n":
                i += 1
            continue

        start_line, start_col = line, col

        if c.isdigit():
            j = i
            if src[i : i + 2].lower() == "0x":
                j += 2
                while j < n and (src[j].isdigit() or src[j].lower() in "abcdef" or src[j] == "_"):
                    j += 1
            else:
                while j < n and (src[j].isdigit() or src[j] == "_"):
                    j += 1
            text = src[i:j]
            clean = text.replace("_", "")
            value = int(clean, 16) if clean.lower().startswith("0x") else int(clean, 10)
            tokens.append(Token("int", text, start_line, start_col, value))
            col += j - i
            i = j
            continue

        if c.isalpha() or c == "_":
            j = i + 1
            while j < n and (src[j].isalnum() or src[j] == "_"):
                j += 1
            text = src[i:j]
            tokens.append(Token("ident", text, start_line, start_col))
            col += j - i
            i = j
            continue

        if c == '"':
            data, j = decode_string(src, i, start_line, start_col)
            tokens.append(Token("string", src[i:j], start_line, start_col, data))
            col += j - i
            i = j
            continue

        two = src[i : i + 2]
        if two in SYMBOLS2:
            tokens.append(Token("sym", two, start_line, start_col))
            i += 2
            col += 2
            continue
        if c in SYMBOLS1:
            tokens.append(Token("sym", c, start_line, start_col))
            i += 1
            col += 1
            continue

        raise CompileError(f"{line}:{col}: unexpected character {c!r}")

    tokens.append(Token("eof", "", line, col))
    return tokens


# ---------------------------------------------------------------------------
# AST
# ---------------------------------------------------------------------------


@dataclass
class Expr:
    pass


@dataclass
class IntLit(Expr):
    value: int


@dataclass
class StrLit(Expr):
    value: bytes


@dataclass
class Ident(Expr):
    name: str


@dataclass
class Unary(Expr):
    op: str
    expr: Expr


@dataclass
class Binary(Expr):
    op: str
    left: Expr
    right: Expr


@dataclass
class Call(Expr):
    name: str
    args: list[Expr]


@dataclass
class Stmt:
    pass


@dataclass
class VarStmt(Stmt):
    name: str
    init: Optional[Expr]


@dataclass
class Assign(Stmt):
    target: str
    op: str
    value: Expr


@dataclass
class ExprStmt(Stmt):
    expr: Expr


@dataclass
class IfStmt(Stmt):
    cond: Expr
    then_block: "Block"
    else_stmt: Optional[object]


@dataclass
class WhileStmt(Stmt):
    cond: Expr
    body: "Block"


@dataclass
class ReturnStmt(Stmt):
    value: Optional[Expr]


@dataclass
class BreakStmt(Stmt):
    pass


@dataclass
class ContinueStmt(Stmt):
    pass


@dataclass
class BlockStmt(Stmt):
    block: "Block"


@dataclass
class Block:
    stmts: list[Stmt] = field(default_factory=list)


@dataclass
class ConstDecl:
    name: str
    expr: Expr


@dataclass
class GlobalVar:
    name: str
    init: Optional[Expr]


@dataclass
class Param:
    name: str
    type: str


@dataclass
class FuncDecl:
    name: str
    params: list[Param]
    ret: str
    body: Optional[Block]
    export: bool = False
    extern: bool = False


@dataclass
class Program:
    items: list[object]


# ---------------------------------------------------------------------------
# Parser
# ---------------------------------------------------------------------------

RESERVED = {
    "const",
    "var",
    "fn",
    "export",
    "extern",
    "if",
    "else",
    "while",
    "return",
    "break",
    "continue",
    "true",
    "false",
    "and",
    "or",
    "not",
}


class Parser:
    def __init__(self, tokens: list[Token], path: str):
        self.tokens = tokens
        self.path = path
        self.i = 0

    def peek(self, n: int = 0) -> Token:
        return self.tokens[min(self.i + n, len(self.tokens) - 1)]

    def at(self, text: str) -> bool:
        return self.peek().text == text

    def accept(self, text: str) -> bool:
        if self.at(text):
            self.i += 1
            return True
        return False

    def expect(self, text: str) -> Token:
        tok = self.peek()
        if tok.text != text:
            self.fail(f"expected {text!r}, got {tok.text!r}", tok)
        self.i += 1
        return tok

    def fail(self, msg: str, tok: Optional[Token] = None) -> None:
        tok = tok or self.peek()
        raise CompileError(f"{tok.line}:{tok.col}: {msg}")

    def expect_ident(self) -> str:
        tok = self.peek()
        if tok.kind != "ident" or tok.text in RESERVED:
            self.fail("expected an identifier", tok)
        self.i += 1
        return tok.text

    def parse_type(self) -> str:
        tok = self.peek()
        if tok.kind != "ident" or tok.text not in ("i32", "u32", "bool", "void"):
            self.fail("expected a type (i32, u32, bool or void)", tok)
        self.i += 1
        return "void" if tok.text == "void" else "i32"

    def parse_program(self) -> Program:
        items: list[object] = []
        while self.peek().kind != "eof":
            if self.accept("const"):
                name = self.expect_ident()
                if self.accept(":"):
                    self.parse_type()
                self.expect("=")
                expr = self.parse_expr()
                self.expect(";")
                items.append(ConstDecl(name, expr))
            elif self.accept("var"):
                name = self.expect_ident()
                if self.accept(":"):
                    self.parse_type()
                init = None
                if self.accept("="):
                    init = self.parse_expr()
                self.expect(";")
                items.append(GlobalVar(name, init))
            elif self.accept("export"):
                self.expect("fn")
                items.append(self.parse_fn(export=True, extern=False))
            elif self.accept("extern"):
                self.expect("fn")
                items.append(self.parse_fn(export=False, extern=True))
            elif self.accept("fn"):
                items.append(self.parse_fn(export=False, extern=False))
            else:
                self.fail(f"unexpected top-level token {self.peek().text!r}")
        return Program(items)

    def parse_fn(self, export: bool, extern: bool) -> FuncDecl:
        name = self.expect_ident()
        self.expect("(")
        params: list[Param] = []
        if not self.at(")"):
            while True:
                pname = self.expect_ident()
                self.expect(":")
                ptype = self.parse_type()
                if ptype == "void":
                    self.fail("parameter cannot be void")
                params.append(Param(pname, ptype))
                if not self.accept(","):
                    break
        self.expect(")")
        ret = "void"
        if self.accept(":"):
            ret = self.parse_type()
        elif self.peek().kind == "ident" and self.peek().text in ("i32", "u32", "bool", "void"):
            ret = self.parse_type()

        if extern:
            self.expect(";")
            return FuncDecl(name, params, ret, None, export, True)

        body = self.parse_block()
        return FuncDecl(name, params, ret, body, export, False)

    def parse_block(self) -> Block:
        self.expect("{")
        block = Block()
        while not self.at("}"):
            if self.peek().kind == "eof":
                self.fail("unterminated block")
            block.stmts.append(self.parse_stmt())
        self.expect("}")
        return block

    def parse_stmt(self) -> Stmt:
        if self.accept("var"):
            name = self.expect_ident()
            if self.accept(":"):
                self.parse_type()
            init = None
            if self.accept("="):
                init = self.parse_expr()
            self.expect(";")
            return VarStmt(name, init)
        if self.accept("if"):
            cond = self.parse_expr()
            then_block = self.parse_block()
            else_stmt = None
            if self.accept("else"):
                if self.at("if"):
                    else_stmt = self.parse_stmt()
                else:
                    else_stmt = self.parse_block()
            return IfStmt(cond, then_block, else_stmt)
        if self.accept("while"):
            cond = self.parse_expr()
            return WhileStmt(cond, self.parse_block())
        if self.accept("return"):
            value = None
            if not self.at(";"):
                value = self.parse_expr()
            self.expect(";")
            return ReturnStmt(value)
        if self.accept("break"):
            self.expect(";")
            return BreakStmt()
        if self.accept("continue"):
            self.expect(";")
            return ContinueStmt()
        if self.at("{"):
            return BlockStmt(self.parse_block())
        if self.accept(";"):
            return BlockStmt(Block())

        # Simple assignment is the only lvalue form.
        if (
            self.peek().kind == "ident"
            and self.peek(1).text in ("=", "+=", "-=", "*=", "/=")
        ):
            name = self.expect_ident()
            op = self.peek().text
            self.i += 1
            value = self.parse_expr()
            self.expect(";")
            return Assign(name, op, value)

        expr = self.parse_expr()
        self.expect(";")
        return ExprStmt(expr)

    def parse_expr(self) -> Expr:
        return self.parse_or()

    def parse_or(self) -> Expr:
        left = self.parse_and()
        while self.at("or") or self.at("||"):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_and())
        return left

    def parse_and(self) -> Expr:
        left = self.parse_equality()
        while self.at("and") or self.at("&&"):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_equality())
        return left

    def parse_equality(self) -> Expr:
        left = self.parse_comparison()
        while self.at("==") or self.at("!="):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_comparison())
        return left

    def parse_comparison(self) -> Expr:
        left = self.parse_additive()
        while self.at("<") or self.at("<=") or self.at(">") or self.at(">="):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_additive())
        return left

    def parse_additive(self) -> Expr:
        left = self.parse_multiplicative()
        while self.at("+") or self.at("-"):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_multiplicative())
        return left

    def parse_multiplicative(self) -> Expr:
        left = self.parse_unary()
        while self.at("*") or self.at("/") or self.at("%"):
            op = self.peek().text
            self.i += 1
            left = Binary(op, left, self.parse_unary())
        return left

    def parse_unary(self) -> Expr:
        if self.at("-") or self.at("!") or self.at("not"):
            op = self.peek().text
            self.i += 1
            return Unary(op, self.parse_unary())
        return self.parse_primary()

    def parse_primary(self) -> Expr:
        tok = self.peek()
        if tok.kind == "int":
            self.i += 1
            return IntLit(int(tok.value))
        if tok.kind == "string":
            self.i += 1
            return StrLit(tok.value)
        if tok.text == "true":
            self.i += 1
            return IntLit(1)
        if tok.text == "false":
            self.i += 1
            return IntLit(0)
        if tok.kind == "ident":
            name = self.expect_ident()
            if self.accept("("):
                args: list[Expr] = []
                if not self.at(")"):
                    while True:
                        args.append(self.parse_expr())
                        if not self.accept(","):
                            break
                self.expect(")")
                return Call(name, args)
            return Ident(name)
        if self.accept("("):
            expr = self.parse_expr()
            self.expect(")")
            return expr
        self.fail(f"expected an expression, got {tok.text!r}", tok)


# ---------------------------------------------------------------------------
# WAT code generation
# ---------------------------------------------------------------------------


@dataclass
class Symbol:
    kind: str  # const, local, global
    wat: Optional[str]
    typ: str
    value: int = 0


BUILTINS: dict[str, tuple[list[str], str]] = {
    "cls": (["i32"], "void"),
    "pset": (["i32", "i32", "i32"], "void"),
    "rect": (["i32", "i32", "i32", "i32", "i32"], "void"),
    "circ": (["i32", "i32", "i32", "i32"], "void"),
    "line": (["i32", "i32", "i32", "i32", "i32"], "void"),
    "tri": (["i32", "i32", "i32", "i32", "i32", "i32", "i32"], "void"),
    "blit": (["i32", "i32", "i32", "i32", "i32", "i32"], "void"),
    "pal": (["i32", "i32"], "void"),
    "text": (["i32", "i32", "i32", "i32"], "void"),
    "btn": (["i32"], "i32"),
    "btnp": (["i32"], "i32"),
    "mx": ([], "i32"),
    "my": ([], "i32"),
    "mbtn": (["i32"], "i32"),
}

BUILTIN_CONSTS = {
    "WIDTH": 320,
    "HEIGHT": 180,
    "LEFT": 0,
    "RIGHT": 1,
    "UP": 2,
    "DOWN": 3,
    "Z": 4,
    "X": 5,
}

BINOPS = {
    "+": "i32.add",
    "-": "i32.sub",
    "*": "i32.mul",
    "/": "i32.div_s",
    "%": "i32.rem_s",
    "==": "i32.eq",
    "!=": "i32.ne",
    "<": "i32.lt_s",
    "<=": "i32.le_s",
    ">": "i32.gt_s",
    ">=": "i32.ge_s",
}


class Compiler:
    def __init__(self, program: Program):
        self.program = program
        self.consts: dict[str, int] = {}
        self.globals: dict[str, Symbol] = {}
        self.funcs: dict[str, FuncDecl] = {}
        self.externs: dict[str, FuncDecl] = {}
        self.used_imports: set[str] = set()
        self.used_externs: set[str] = set()
        self.strings: dict[bytes, int] = {}
        self.data: list[tuple[int, bytes]] = []
        self.next_data = 0
        self.global_lines: list[str] = []
        self.func_blocks: list[list[str]] = []
        self.scopes: list[dict[str, Symbol]] = []
        self.locals: list[str] = []
        self.local_counter = 0
        self.loops: list[tuple[str, str]] = []
        self.label_counter = 0
        self.current_ret = "void"
        self.current_out: list[str] = []

    # -- errors ---------------------------------------------------------

    def fail(self, msg: str) -> None:
        raise CompileError(msg)

    # -- symbols --------------------------------------------------------

    def resolve(self, name: str) -> Symbol:
        for scope in reversed(self.scopes):
            if name in scope:
                return scope[name]
        if name in self.globals:
            return self.globals[name]
        if name in self.consts:
            return Symbol("const", None, "i32", self.consts[name])
        if name in BUILTIN_CONSTS:
            return Symbol("const", None, "i32", BUILTIN_CONSTS[name])
        self.fail(f"unknown name {name!r}")
        raise AssertionError

    def declare(self, name: str, sym: Symbol) -> None:
        scope = self.scopes[-1]
        if name in scope:
            self.fail(f"{name!r} is already declared in this scope")
        scope[name] = sym

    def push_scope(self) -> None:
        self.scopes.append({})

    def pop_scope(self) -> None:
        self.scopes.pop()

    # -- constant evaluation -------------------------------------------

    def const_eval(self, expr: Expr) -> int:
        if isinstance(expr, IntLit):
            return expr.value
        if isinstance(expr, Ident):
            if expr.name in self.consts:
                return self.consts[expr.name]
            if expr.name in BUILTIN_CONSTS:
                return BUILTIN_CONSTS[expr.name]
            self.fail(f"constant expression cannot use {expr.name!r}")
        if isinstance(expr, Unary):
            v = self.const_eval(expr.expr)
            if expr.op == "-":
                return -v
            if expr.op in ("!", "not"):
                return 0 if v != 0 else 1
        if isinstance(expr, Binary):
            a = self.const_eval(expr.left)
            b = self.const_eval(expr.right)
            if expr.op == "+":
                return a + b
            if expr.op == "-":
                return a - b
            if expr.op == "*":
                return a * b
            if expr.op == "/":
                if b == 0:
                    return 0
                q = abs(a) // abs(b)
                return -q if (a < 0) != (b < 0) else q
            if expr.op == "%":
                if b == 0:
                    return 0
                q = abs(a) // abs(b)
                if (a < 0) != (b < 0):
                    q = -q
                return a - q * b
            if expr.op == "==":
                return 1 if a == b else 0
            if expr.op == "!=":
                return 1 if a != b else 0
            if expr.op == "<":
                return 1 if a < b else 0
            if expr.op == "<=":
                return 1 if a <= b else 0
            if expr.op == ">":
                return 1 if a > b else 0
            if expr.op == ">=":
                return 1 if a >= b else 0
            if expr.op in ("and", "&&"):
                return 1 if (a != 0 and b != 0) else 0
            if expr.op in ("or", "||"):
                return 1 if (a != 0 or b != 0) else 0
        self.fail("expected a constant expression")

    # -- strings --------------------------------------------------------

    def intern_string(self, data: bytes) -> int:
        if data in self.strings:
            return self.strings[data]
        offset = self.next_data
        self.strings[data] = offset
        self.data.append((offset, data + b"\0"))
        self.next_data += len(data) + 1
        if self.next_data > 65536:
            self.fail("string data does not fit in the cart's 64 KiB memory")
        return offset

    # -- expression types ----------------------------------------------

    def expr_type(self, expr: Expr) -> str:
        if isinstance(expr, (IntLit, StrLit, Ident, Unary, Binary)):
            if isinstance(expr, Ident):
                return self.resolve(expr.name).typ
            return "i32"
        if isinstance(expr, Call):
            if expr.name in BUILTINS:
                return BUILTINS[expr.name][1]
            if expr.name in self.funcs:
                return self.funcs[expr.name].ret
            if expr.name in self.externs:
                return self.externs[expr.name].ret
            self.fail(f"unknown function {expr.name!r}")
        self.fail("internal: unknown expression")
        raise AssertionError

    def require_i32(self, expr: Expr, what: str) -> None:
        if self.expr_type(expr) == "void":
            self.fail(f"{what} cannot be void")

    # -- expressions ----------------------------------------------------

    def emit_expr(self, expr: Expr) -> None:
        out = self.current_out

        if isinstance(expr, IntLit):
            out.append(f"i32.const {expr.value}")
            return
        if isinstance(expr, StrLit):
            out.append(f"i32.const {self.intern_string(expr.value)}")
            return
        if isinstance(expr, Ident):
            sym = self.resolve(expr.name)
            if sym.kind == "const":
                out.append(f"i32.const {sym.value}")
            elif sym.kind == "local":
                out.append(f"local.get {sym.wat}")
            else:
                out.append(f"global.get {sym.wat}")
            return
        if isinstance(expr, Unary):
            if expr.op == "-":
                self.require_i32(expr.expr, "unary '-' operand")
                out.append("i32.const 0")
                self.emit_expr(expr.expr)
                out.append("i32.sub")
            elif expr.op in ("!", "not"):
                self.require_i32(expr.expr, "unary '!' operand")
                self.emit_expr(expr.expr)
                out.append("i32.eqz")
            else:
                self.fail(f"unknown unary operator {expr.op!r}")
            return
        if isinstance(expr, Binary):
            self.require_i32(expr.left, f"left operand of {expr.op!r}")
            self.require_i32(expr.right, f"right operand of {expr.op!r}")
            if expr.op in ("and", "&&", "or", "||"):
                self.emit_expr(expr.left)
                out.append("if (result i32)")
                if expr.op in ("and", "&&"):
                    self.emit_expr(expr.right)
                    out.append("i32.eqz")
                    out.append("i32.eqz")
                else:
                    out.append("i32.const 1")
                out.append("else")
                if expr.op in ("and", "&&"):
                    out.append("i32.const 0")
                else:
                    self.emit_expr(expr.right)
                    out.append("i32.eqz")
                    out.append("i32.eqz")
                out.append("end")
                return
            self.emit_expr(expr.left)
            self.emit_expr(expr.right)
            if expr.op in BINOPS:
                out.append(BINOPS[expr.op])
            else:
                self.fail(f"unknown binary operator {expr.op!r}")
            return
        if isinstance(expr, Call):
            self.check_call(expr)
            for arg in expr.args:
                self.require_i32(arg, f"argument to {expr.name}")
                self.emit_expr(arg)
            if expr.name in BUILTINS:
                out.append(f"call $imp_{expr.name}")
            elif expr.name in self.externs:
                out.append(f"call $ext_{expr.name}")
            else:
                out.append(f"call $fn_{expr.name}")
            return

        self.fail("internal: unknown expression")

    def check_call(self, call: Call) -> None:
        if call.name in BUILTINS:
            params, _ = BUILTINS[call.name]
            if len(params) != len(call.args):
                self.fail(
                    f"{call.name} expects {len(params)} argument(s), got {len(call.args)}"
                )
            self.used_imports.add(call.name)
            return
        if call.name in self.funcs:
            decl = self.funcs[call.name]
            if len(decl.params) != len(call.args):
                self.fail(
                    f"{call.name} expects {len(decl.params)} argument(s), got {len(call.args)}"
                )
            return
        if call.name in self.externs:
            decl = self.externs[call.name]
            if len(decl.params) != len(call.args):
                self.fail(
                    f"{call.name} expects {len(decl.params)} argument(s), got {len(call.args)}"
                )
            self.used_externs.add(call.name)
            return
        self.fail(f"unknown function {call.name!r}")

    # -- statements -----------------------------------------------------

    def emit_block(self, block: Block, scoped: bool = True) -> None:
        if scoped:
            self.push_scope()
        for stmt in block.stmts:
            self.emit_stmt(stmt)
        if scoped:
            self.pop_scope()

    def emit_stmt(self, stmt: Stmt) -> None:
        out = self.current_out

        if isinstance(stmt, VarStmt):
            wat = f"$loc{self.local_counter}"
            self.local_counter += 1
            self.locals.append(wat)
            self.declare(stmt.name, Symbol("local", wat, "i32"))
            if stmt.init is not None:
                if self.expr_type(stmt.init) == "void":
                    self.fail(f"cannot assign void to {stmt.name!r}")
                self.emit_expr(stmt.init)
            else:
                out.append("i32.const 0")
            out.append(f"local.set {wat}")
            return

        if isinstance(stmt, Assign):
            sym = self.resolve(stmt.target)
            if sym.kind == "const":
                self.fail(f"cannot assign to constant {stmt.target!r}")
            if self.expr_type(stmt.value) == "void":
                self.fail(f"cannot assign void to {stmt.target!r}")
            if stmt.op == "=":
                self.emit_expr(stmt.value)
            else:
                if sym.kind == "local":
                    out.append(f"local.get {sym.wat}")
                else:
                    out.append(f"global.get {sym.wat}")
                self.emit_expr(stmt.value)
                out.append(
                    {
                        "+=": "i32.add",
                        "-=": "i32.sub",
                        "*=": "i32.mul",
                        "/=": "i32.div_s",
                    }[stmt.op]
                )
            if sym.kind == "local":
                out.append(f"local.set {sym.wat}")
            else:
                out.append(f"global.set {sym.wat}")
            return

        if isinstance(stmt, ExprStmt):
            typ = self.expr_type(stmt.expr)
            self.emit_expr(stmt.expr)
            if typ != "void":
                out.append("drop")
            return

        if isinstance(stmt, IfStmt):
            self.require_i32(stmt.cond, "if condition")
            self.emit_expr(stmt.cond)
            out.append("if")
            self.emit_block(stmt.then_block)
            if stmt.else_stmt is not None:
                out.append("else")
                if isinstance(stmt.else_stmt, IfStmt):
                    self.emit_stmt(stmt.else_stmt)
                else:
                    self.emit_block(stmt.else_stmt)
            out.append("end")
            return

        if isinstance(stmt, WhileStmt):
            self.label_counter += 1
            n = self.label_counter
            brk = f"$brk{n}"
            cont = f"$lp{n}"
            self.require_i32(stmt.cond, "while condition")
            out.append(f"block {brk}")
            out.append(f"loop {cont}")
            self.emit_expr(stmt.cond)
            out.append("i32.eqz")
            out.append(f"br_if {brk}")
            self.loops.append((brk, cont))
            self.emit_block(stmt.body)
            self.loops.pop()
            out.append(f"br {cont}")
            out.append("end")
            out.append("end")
            return

        if isinstance(stmt, ReturnStmt):
            if self.current_ret == "void":
                if stmt.value is not None:
                    self.fail("void function cannot return a value")
            else:
                if stmt.value is None:
                    self.fail("function must return a value")
                self.require_i32(stmt.value, "return value")
                self.emit_expr(stmt.value)
            out.append("return")
            return

        if isinstance(stmt, BreakStmt):
            if not self.loops:
                self.fail("break outside a loop")
            out.append(f"br {self.loops[-1][0]}")
            return

        if isinstance(stmt, ContinueStmt):
            if not self.loops:
                self.fail("continue outside a loop")
            out.append(f"br {self.loops[-1][1]}")
            return

        if isinstance(stmt, BlockStmt):
            self.emit_block(stmt.block)
            return

        self.fail("internal: unknown statement")

    # -- functions ------------------------------------------------------

    def emit_function(self, decl: FuncDecl) -> None:
        self.current_ret = decl.ret
        self.locals = []
        self.local_counter = 0
        self.loops = []
        self.scopes = [{}]
        self.current_out = []

        for idx, param in enumerate(decl.params):
            wat = f"$p{idx}"
            self.declare(param.name, Symbol("local", wat, "i32"))

        self.emit_block(decl.body)

        if decl.ret != "void":
            self.current_out.append("unreachable")

        lines: list[str] = []
        head = f"(func $fn_{decl.name}"
        if decl.export:
            head += f' (export "{decl.name}")'
        for idx, param in enumerate(decl.params):
            head += f" (param $p{idx} i32)"
        if decl.ret != "void":
            head += " (result i32)"
        for wat in self.locals:
            head += f" (local {wat} i32)"
        lines.append(head)
        for line in self.current_out:
            lines.append("  " + line)
        lines.append(")")
        self.func_blocks.append(lines)

    # -- top level ------------------------------------------------------

    def compile(self) -> str:
        items = self.program.items

        # Constants first, in source order, so functions and globals see them.
        for item in items:
            if isinstance(item, ConstDecl):
                if item.name in self.consts:
                    self.fail(f"constant {item.name!r} is already declared")
                self.consts[item.name] = self.const_eval(item.expr)

        # Register functions and externs before generating bodies, so calls
        # can be checked regardless of declaration order.
        for item in items:
            if not isinstance(item, FuncDecl):
                continue
            if item.name in BUILTINS:
                self.fail(f"{item.name!r} is a built-in wex function")
            if item.name in self.funcs or item.name in self.externs:
                self.fail(f"function {item.name!r} is already declared")
            if item.extern:
                self.externs[item.name] = item
            else:
                self.funcs[item.name] = item

        # Globals.
        for item in items:
            if isinstance(item, GlobalVar):
                if item.name in self.globals or item.name in self.consts:
                    self.fail(f"global {item.name!r} is already declared")
                value = self.const_eval(item.init) if item.init is not None else 0
                wat = f"$gl_{item.name}"
                self.globals[item.name] = Symbol("global", wat, "i32")
                self.global_lines.append(
                    f"(global {wat} (mut i32) (i32.const {value}))"
                )

        # Function bodies (this also collects string data and used imports).
        for item in items:
            if isinstance(item, FuncDecl) and not item.extern:
                self.emit_function(item)

        module: list[str] = ["(module"]

        for name in sorted(self.used_imports):
            params, ret = BUILTINS[name]
            sig = "".join(f" (param {p})" for p in params)
            if ret != "void":
                sig += " (result i32)"
            module.append(f'  (import "env" "{name}" (func $imp_{name}{sig}))')

        for name in sorted(self.used_externs):
            decl = self.externs[name]
            sig = "".join(f" (param {p.type})" for p in decl.params)
            if decl.ret != "void":
                sig += " (result i32)"
            module.append(f'  (import "env" "{name}" (func $ext_{name}{sig}))')

        if self.data:
            module.append("  (memory 1)")

        for line in self.global_lines:
            module.append("  " + line)

        for offset, data in self.data:
            module.append(f"  (data (i32.const {offset}) {wat_string(data)})")

        for block in self.func_blocks:
            for line in block:
                module.append("  " + line)

        module.append(")")
        return "\n".join(module) + "\n"


def wat_string(data: bytes) -> str:
    out = ['"']
    for b in data:
        if 32 <= b < 127 and b not in (34, 92):
            out.append(chr(b))
        else:
            out.append(f"\\{b:02x}")
    out.append('"')
    return "".join(out)


# ---------------------------------------------------------------------------
# Driver
# ---------------------------------------------------------------------------


def compile_source(src: str, path: str) -> str:
    tokens = tokenize(src)
    program = Parser(tokens, path).parse_program()
    return Compiler(program).compile()


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="wig",
        description="Compile a Wig source file to WebAssembly through WAT.",
    )
    ap.add_argument("input", help="input .wig file")
    ap.add_argument("-o", "--output", help="output .wasm path")
    ap.add_argument("--wat", help="also write the generated WAT here")
    ap.add_argument(
        "--print-wat",
        action="store_true",
        help="print the generated WAT to stdout",
    )
    args = ap.parse_args(argv)

    try:
        with open(args.input, "r", encoding="utf-8") as f:
            src = f.read()
    except OSError as e:
        print(f"wig: {e}", file=sys.stderr)
        return 1

    try:
        wat = compile_source(src, args.input)
    except CompileError as e:
        print(f"{args.input}:{e}", file=sys.stderr)
        return 1

    output = args.output
    if output is None:
        base, _ = os.path.splitext(args.input)
        output = base + ".wasm"

    if args.wat:
        with open(args.wat, "w", encoding="utf-8") as f:
            f.write(wat)
        wat_path = args.wat
        cleanup = False
    else:
        fd, wat_path = tempfile.mkstemp(suffix=".wat", prefix="wig-")
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(wat)
        cleanup = True

    if args.print_wat:
        print(wat, end="")

    if shutil.which("wat2wasm") is None:
        print("wig: wat2wasm not found in PATH", file=sys.stderr)
        if cleanup:
            os.unlink(wat_path)
        return 1

    proc = subprocess.run(
        ["wat2wasm", wat_path, "-o", output],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        print(proc.stderr, end="", file=sys.stderr)
        if cleanup:
            kept = output + ".wat"
            shutil.copyfile(wat_path, kept)
            print(f"wig: WAT kept at {kept}", file=sys.stderr)
        return 1

    if cleanup:
        os.unlink(wat_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
