import Base
import ./Wire.bend as W

# Ws: a WebSocket's wire (RFC 6455), the part that is only bytes: the
# opening handshake read and answered, frames written and read. Serve.bend
# runs a socket on it (wr.Ws).
#
# What it means:
#
#   - `ws.key(req)`: the request is an opening handshake (section 4.2.1):
#     GET, HTTP/1.1, an Upgrade header with the token "websocket" and a
#     Connection header with the token "Upgrade" (case aside), version 13,
#     a key that is 16 bytes in base 64; Some(the key), else None.
#   - `ws.accept(key)`: Sec-WebSocket-Accept, base 64 of the SHA-1 of the
#     key and the protocol's GUID ("dGhlIHNhbXBsZSBub25jZQ==" is
#     "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", the RFC's own example).
#   - `ws.frame(op, bytes)`: a whole frame as a server sends one (FIN set,
#     no mask); `ws.text(s)` a text frame of s's UTF-8.
#   - `ws.read(bytes, max)`: the first frame of the bytes a client sent:
#     ws.Frame{fin, op, data (unmasked), rest}, ws.Need{} (not all of it
#     yet), or ws.Bad{code}: the close code its fault calls for (1002 a
#     frame no client sends: no mask, a reserved bit or opcode, a control
#     frame fragmented or over 125 bytes; 1009 one over `max` bytes).
#
# SHA-1 and base 64 are here, small, for the handshake alone (so that the
# library needs no other).
#
# Every def is prefixed `ws.` (a program's defs share one namespace).

# SHA-1 (FIPS 180-4)
# ------------------

type ws.S is Data:
  ws.S{a: U32, b: U32, c: U32, d: U32, e: U32}

def ws.rotl(+x: U32, n: Nat, m: Nat) -> U32:
  U32.or(U32.shln(x, n), U32.shrn(x, m))

def ws.h0() -> ws.S:
  ws.S{1732584193, 4023233417, 2562383102, 271733878, 3285377520}

def ws.at(xs: List<&2, U32>, n: Nat) -> U32:
  match xs:
    case Nil{}:
      0
    case Con{x, t}:
      match n:
        case 0n:
          x
        case 1n+p:
          ws.at(t, p)

def ws.drop1(xs: List<&2, U32>) -> List<&2, U32>:
  match xs:
    case Nil{}:
      []
    case Con{x, t}:
      t

# the 80 words of a block from its first 16: `win` the last 16 so far
def ws.sched(fuel: Nat, +win: List<&2, U32>) -> List<&2, U32>:
  match fuel:
    case 0n:
      []
    case 1n+p:
      +w = ws.rotl(U32.xor(U32.xor(ws.at(win, 13n), ws.at(win, 8n)), U32.xor(ws.at(win, 2n), ws.at(win, 0n))), 1n, 31n)
      w <> ws.sched(p, List.append(&2, U32, ws.drop1(win), [w]))

def ws.word(+b0: U32, +b1: U32, +b2: U32, +b3: U32) -> U32:
  U32.or(U32.or(U32.shln(b0, 24n), U32.shln(b1, 16n)), U32.or(U32.shln(b2, 8n), b3))

def ws.words(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Con{a, Con{b, Con{c, Con{d, t}}}}:
      ws.word(a, b, c, d) <> ws.words(t)
    case x:
      []

def ws.f(+t: U32, +b: U32, +c: U32, +d: U32) -> U32:
  W.wr.if(U32, U32.is_lt(t, 20), u => U32.or(U32.and(b, c), U32.and(U32.not(b), d)), u =>
  W.wr.if(U32, U32.is_lt(t, 40), u => U32.xor(U32.xor(b, c), d), u =>
  W.wr.if(U32, U32.is_lt(t, 60), u => U32.or(U32.or(U32.and(b, c), U32.and(b, d)), U32.and(c, d)), u =>
    U32.xor(U32.xor(b, c), d))))

def ws.k(+t: U32) -> U32:
  W.wr.if(U32, U32.is_lt(t, 20), u => 1518500249, u =>
  W.wr.if(U32, U32.is_lt(t, 40), u => 1859775393, u =>
  W.wr.if(U32, U32.is_lt(t, 60), u => 2400959708, u => 3395469782)))

def ws.round(s: ws.S, +t: U32, +w: U32) -> ws.S:
  match s:
    case ws.S{+a, +b, +c, +d, +e}:
      ws.S{U32.add(U32.add(U32.add(ws.rotl(a, 5n, 27n), ws.f(t, b, c, d)), U32.add(e, ws.k(t))), w), a, ws.rotl(b, 30n, 2n), c, d}

def ws.rounds(ws: List<&2, U32>, +t: U32, s: ws.S) -> ws.S:
  match ws:
    case Nil{}:
      s
    case Con{+w, rest}:
      ws.rounds(rest, U32.add(t, 1), ws.round(s, t, w))

def ws.plus(s: ws.S, t: ws.S) -> ws.S:
  match s t:
    case ws.S{a, b, c, d, e} ws.S{a2, b2, c2, d2, e2}:
      ws.S{U32.add(a, a2), U32.add(b, b2), U32.add(c, c2), U32.add(d, d2), U32.add(e, e2)}

def ws.block(+w16: List<&2, U32>, +st: ws.S) -> ws.S:
  ws.plus(st, ws.rounds(List.append(&2, U32, w16, ws.sched(64n, w16)), 0, st))

# `fuel` blocks of 16 words
def ws.blocks(fuel: Nat, +ws: List<&2, U32>, +st: ws.S) -> ws.S:
  match fuel:
    case 0n:
      st
    case 1n+p:
      ws.blocks(p, List.drop(&2, U32, ws, 16n), ws.block(List.take(&2, U32, ws, 16n), st))

def ws.zeros(n: Nat) -> List<&2, U32>:
  match n:
    case 0n:
      []
    case 1n+p:
      0 <> ws.zeros(p)

def ws.be(+x: U32) -> List<&2, U32>:
  [U32.and(U32.shrn(x, 24n), 255), U32.and(U32.shrn(x, 16n), 255), U32.and(U32.shrn(x, 8n), 255), U32.and(x, 255)]

# the message, 0x80, zeros to 56 mod 64, its length in bits (64 bits)
def ws.pad(+bs: List<&2, U32>) -> List<&2, U32>:
  +n = U32.from_nat(List.length(&2, U32, bs))
  List.append(&2, U32, bs, List.append(&2, U32, 128 <> ws.zeros(U32.to_nat(U32.and(U32.sub(55, U32.and(n, 63)), 63))), List.append(&2, U32, ws.be(U32.shrn(n, 29n)), ws.be(U32.shln(n, 3n)))))

def ws.digest(s: ws.S) -> List<&2, U32>:
  match s:
    case ws.S{a, b, c, d, e}:
      List.append(&2, U32, ws.be(a), List.append(&2, U32, ws.be(b), List.append(&2, U32, ws.be(c), List.append(&2, U32, ws.be(d), ws.be(e)))))

def ws.sha1.of(+ws: List<&2, U32>) -> List<&2, U32>:
  ws.digest(ws.blocks(Nat.div(List.length(&2, U32, ws), 16n), ws, ws.h0()))

def ws.sha1(+bs: List<&2, U32>) -> List<&2, U32>:
  ws.sha1.of(ws.words(ws.pad(bs)))

# Base 64 (RFC 4648, the standard alphabet, padded)
# -------------------------------------------------

def ws.b64.char(+v: U32) -> Char:
  W.wr.if(Char, U32.is_lt(v, 26), u => Chr{U32.add(v, 65)}, u =>
  W.wr.if(Char, U32.is_lt(v, 52), u => Chr{U32.add(v, 71)}, u =>
  W.wr.if(Char, U32.is_lt(v, 62), u => Chr{U32.sub(v, 4)}, u =>
  W.wr.if(Char, U32.is_eq(v, 62), u => '+', u => '/'))))

def ws.b64.three(+a: U32, +b: U32, +c: U32) -> String:
  +n = U32.or(U32.or(U32.shln(a, 16n), U32.shln(b, 8n)), c)
  SCon{ws.b64.char(U32.shrn(n, 18n)), SCon{ws.b64.char(U32.and(U32.shrn(n, 12n), 63)), SCon{ws.b64.char(U32.and(U32.shrn(n, 6n), 63)), SCon{ws.b64.char(U32.and(n, 63)), SNil{}}}}}

def ws.b64(bs: List<&2, U32>) -> String:
  match bs:
    case Nil{}:
      ""
    case Con{a, Nil{}}:
      String.take(ws.b64.three(a, 0, 0), 2n) ++ "=="
    case Con{a, Con{b, Nil{}}}:
      String.take(ws.b64.three(a, b, 0), 3n) ++ "="
    case Con{a, Con{b, Con{c, t}}}:
      ws.b64.three(a, b, c) ++ ws.b64(t)

# The opening handshake
# ---------------------

def ws.guid() -> String:
  "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

def ws.accept(+key: String) -> String:
  ws.b64(ws.sha1(W.wr.utf8.of(key ++ ws.guid())))

# a header's comma-separated tokens has this one (case aside)
def ws.tokens.has(ts: List<&2, String>, +want: String) -> Bool:
  match ts:
    case Nil{}:
      False{}
    case Con{t, rest}:
      String.eq(String.to_lower(String.trim(t)), want) || ws.tokens.has(rest, want)

def ws.token(+v: String, +want: String) -> Bool:
  ws.tokens.has(String.split(v, ','), want)

def ws.b64.digit(+c: U32) -> Bool:
  (U32.is_ge(c, 65) && U32.is_le(c, 90)) || (U32.is_ge(c, 97) && U32.is_le(c, 122)) || (U32.is_ge(c, 48) && U32.is_le(c, 57)) || U32.is_eq(c, 43) || U32.is_eq(c, 47)

def ws.b64.digits(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{Chr{+c}, t}:
      ws.b64.digit(c) && ws.b64.digits(t)

# 16 bytes in base 64: 22 digits and "=="
def ws.key.ok(+k: String) -> Bool:
  Nat.is_eq(String.length(k), 24n) && String.ends_with(k, "==") && ws.b64.digits(String.take(k, 22n))

def ws.key.of(ok: Bool, +k: String) -> Maybe<&2, String>:
  match ok:
    case True{}:
      Some{k}
    case False{}:
      None{}

def ws.key(+req: W.wr.Req) -> Maybe<&2, String>:
  match req:
    case W.wr.Req{+m, +v, p, raw, q, +hs, b, x}:
      +k = String.trim(W.wr.header(hs, "sec-websocket-key"))
      ws.key.of(String.eq(m, "GET") && String.eq(v, "HTTP/1.1") && ws.token(W.wr.header(hs, "upgrade"), "websocket") && ws.token(W.wr.header(hs, "connection"), "upgrade") && String.eq(String.trim(W.wr.header(hs, "sec-websocket-version")), "13") && ws.key.ok(k), k)

# the 101 that opens it
def ws.opened(+key: String) -> String:
  "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " ++ ws.accept(key) ++ "\r\n\r\n"

# Frames
# ------

def ws.op.text() -> U32:
  1

def ws.op.close() -> U32:
  8

def ws.op.ping() -> U32:
  9

def ws.op.pong() -> U32:
  10

def ws.len(+n: U32) -> List<&2, U32>:
  W.wr.if(List<&2, U32>, U32.is_lt(n, 126), u => [n], u =>
  W.wr.if(List<&2, U32>, U32.is_lt(n, 65536), u => [126, U32.shrn(n, 8n), U32.and(n, 255)], u =>
    List.append(&2, U32, [127, 0, 0, 0, 0], ws.be(n))))

# a whole frame as a server sends one: FIN, the opcode, no mask
def ws.frame(+op: U32, +data: List<&2, U32>) -> List<&2, U32>:
  List.append(&2, U32, U32.or(128, op) <> ws.len(U32.from_nat(List.length(&2, U32, data))), data)

def ws.text(s: String) -> List<&2, U32>:
  ws.frame(ws.op.text(), W.wr.utf8.of(s))

# a close frame with its code
def ws.close(+code: U32) -> List<&2, U32>:
  ws.frame(ws.op.close(), [U32.shrn(code, 8n), U32.and(code, 255)])

type ws.Got is Data:
  ws.Frame{fin: Bool, op: U32, data: List<&2, U32>, rest: List<&2, U32>}
  ws.Need{}
  ws.Bad{code: U32}

def ws.unmask(bs: List<&2, U32>, +m: List<&2, U32>, +i: U32) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{b, t}:
      U32.xor(b, ws.at(m, U32.to_nat(U32.and(i, 3)))) <> ws.unmask(t, m, U32.add(i, 1))

def ws.payload(+n: U32, +fin: Bool, +op: U32, +bs: List<&2, U32>) -> ws.Got:
  +m = List.take(&2, U32, bs, 4n)
  +rest = List.drop(&2, U32, bs, 4n)
  W.wr.if(ws.Got, Nat.is_lt(List.length(&2, U32, rest), U32.to_nat(n)), u => ws.Need{}, u =>
    ws.Frame{fin, op, ws.unmask(List.take(&2, U32, rest, U32.to_nat(n)), m, 0), List.drop(&2, U32, rest, U32.to_nat(n))})

def ws.sized(+n: U32, +max: U32, +fin: Bool, +op: U32, bs: List<&2, U32>) -> ws.Got:
  W.wr.if(ws.Got, U32.is_gt(n, max), u => ws.Bad{1009}, u =>
  W.wr.if(ws.Got, U32.is_ge(op, 8) && (Bool.not(fin) || U32.is_gt(n, 125)), u => ws.Bad{1002}, u =>
    ws.payload(n, fin, op, bs)))

# the length after the first two bytes: 7 bits, 16 or 64 (one past 32 bits
# is past any `max`)
def ws.lengthed(+l7: U32, +max: U32, +fin: Bool, +op: U32, +bs: List<&2, U32>) -> ws.Got:
  W.wr.if(ws.Got, U32.is_lt(l7, 126), u => ws.sized(l7, max, fin, op, bs), u =>
  W.wr.if(ws.Got, U32.is_eq(l7, 126), u =>
    W.wr.if(ws.Got, Nat.is_lt(List.length(&2, U32, bs), 2n), u => ws.Need{}, u =>
      ws.sized(U32.or(U32.shln(ws.at(bs, 0n), 8n), ws.at(bs, 1n)), max, fin, op, List.drop(&2, U32, bs, 2n))), u =>
    W.wr.if(ws.Got, Nat.is_lt(List.length(&2, U32, bs), 8n), u => ws.Need{}, u =>
      W.wr.if(ws.Got, U32.is_ne(U32.or(U32.or(ws.at(bs, 0n), ws.at(bs, 1n)), U32.or(ws.at(bs, 2n), ws.at(bs, 3n))), 0), u => ws.Bad{1009}, u =>
        ws.sized(ws.word(ws.at(bs, 4n), ws.at(bs, 5n), ws.at(bs, 6n), ws.at(bs, 7n)), max, fin, op, List.drop(&2, U32, bs, 8n))))))

def ws.known(+op: U32) -> Bool:
  U32.is_le(op, 2) || (U32.is_ge(op, 8) && U32.is_le(op, 10))

def ws.head(+b0: U32, +b1: U32, +max: U32, bs: List<&2, U32>) -> ws.Got:
  W.wr.if(ws.Got, U32.is_ne(U32.and(b0, 112), 0) || Bool.not(ws.known(U32.and(b0, 15))) || U32.is_eq(U32.and(b1, 128), 0), u => ws.Bad{1002}, u =>
    ws.lengthed(U32.and(b1, 127), max, U32.is_ne(U32.and(b0, 128), 0), U32.and(b0, 15), bs))

# the first frame of what a client sent (its frames are masked)
def ws.read(bs: List<&2, U32>, +max: U32) -> ws.Got:
  match bs:
    case Con{b0, Con{b1, t}}:
      ws.head(b0, b1, max, t)
    case x:
      ws.Need{}
