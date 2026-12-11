import Base
import ../Wire.bend as W
import ../Ws.bend as S

# Ws.bend against worked values: FIPS 180's SHA-1 examples, RFC 6455's own
# (the handshake's accept key; section 5.7's frames), and frames read
# whole, in part and refused.   bend probe/Ws.bend

type T is Data:
  T{+name: String, +ok: Bool}

def hex.digit(+d: U32) -> Char:
  Bool.pick(Char, U32.is_lt(d, 10), Chr{U32.add(d, 48)}, Chr{U32.add(d, 87)})

def hex(bs: List<&2, U32>) -> String:
  match bs:
    case Nil{}:
      ""
    case Con{+b, t}:
      SCon{hex.digit(U32.shrn(b, 4n)), SCon{hex.digit(U32.and(b, 15)), hex(t)}}

def bytes.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{x, xs} Con{y, ys}:
      U32.is_eq(x, y) && bytes.eq(xs, ys)
    case x y:
      False{}

def sha(+s: String, +want: String) -> T:
  T{"sha1 " ++ s, String.eq(hex(S.ws.sha1(W.wr.utf8.of(s))), want)}

# a frame read: its FIN, opcode, data and what follows
def got.is(g: S.ws.Got, +fin: Bool, +op: U32, +data: List<&2, U32>, +rest: List<&2, U32>) -> Bool:
  match g:
    case S.ws.Frame{f, o, d, r}:
      U32.is_eq(Bool.to_u32(f), Bool.to_u32(fin)) && U32.is_eq(o, op) && bytes.eq(d, data) && bytes.eq(r, rest)
    case x:
      False{}

def got.need(g: S.ws.Got) -> Bool:
  match g:
    case S.ws.Need{}:
      True{}
    case x:
      False{}

def got.bad(g: S.ws.Got, +code: U32) -> Bool:
  match g:
    case S.ws.Bad{c}:
      U32.is_eq(c, code)
    case x:
      False{}

def req(hs: List<&2, W.wr.H>) -> W.wr.Req:
  W.wr.Req{"GET", "HTTP/1.1", ["live"], "/live", [], hs, [], ""}

def key.is(m: Maybe<&2, String>, +want: String) -> Bool:
  match m:
    case Some{k}:
      String.eq(k, want)
    case None{}:
      False{}

def key.none(m: Maybe<&2, String>) -> Bool:
  match m:
    case Some{k}:
      False{}
    case None{}:
      True{}

def hs.good() -> List<&2, W.wr.H>:
  [W.wr.H{"host", "x"}, W.wr.H{"upgrade", "WebSocket"}, W.wr.H{"connection", "keep-alive, Upgrade"}, W.wr.H{"sec-websocket-key", "dGhlIHNhbXBsZSBub25jZQ=="}, W.wr.H{"sec-websocket-version", "13"}]

# 300 bytes of 7
def sevens(n: Nat) -> List<&2, U32>:
  match n:
    case 0n:
      []
    case 1n+p:
      7 <> sevens(p)

def cases() -> List<&2, T>:
  [ sha("", "da39a3ee5e6b4b0d3255bfef95601890afd80709")
  , sha("abc", "a9993e364706816aba3e25717850c26c9cd0d89d")
  , sha("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
  , sha("The quick brown fox jumps over the lazy dog", "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12")
  , T{"accept (RFC 6455 1.3)", String.eq(S.ws.accept("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")}
  , T{"key of a handshake", key.is(S.ws.key(req(hs.good())), "dGhlIHNhbXBsZSBub25jZQ==")}
  , T{"no upgrade", key.none(S.ws.key(req([W.wr.H{"connection", "Upgrade"}, W.wr.H{"sec-websocket-key", "dGhlIHNhbXBsZSBub25jZQ=="}, W.wr.H{"sec-websocket-version", "13"}])))}
  , T{"version 8", key.none(S.ws.key(req([W.wr.H{"upgrade", "websocket"}, W.wr.H{"connection", "Upgrade"}, W.wr.H{"sec-websocket-key", "dGhlIHNhbXBsZSBub25jZQ=="}, W.wr.H{"sec-websocket-version", "8"}])))}
  , T{"a short key", key.none(S.ws.key(req([W.wr.H{"upgrade", "websocket"}, W.wr.H{"connection", "Upgrade"}, W.wr.H{"sec-websocket-key", "dGhlIHNhbXBsZQ=="}, W.wr.H{"sec-websocket-version", "13"}])))}
  , T{"a POST", key.none(S.ws.key(W.wr.Req{"POST", "HTTP/1.1", ["live"], "/live", [], hs.good(), [], ""}))}
  , T{"text frame (5.7)", bytes.eq(S.ws.text("Hello"), [129, 5, 72, 101, 108, 108, 111])}
  , T{"300 bytes' length", bytes.eq(List.take(&2, U32, S.ws.frame(2, sevens(300n)), 4n), [130, 126, 1, 44])}
  , T{"70000 bytes' length", bytes.eq(S.ws.len(70000), [127, 0, 0, 0, 0, 0, 1, 17, 112])}
  , T{"close 1000", bytes.eq(S.ws.close(1000), [136, 2, 3, 232])}
  , T{"masked Hello (5.7)", got.is(S.ws.read([129, 133, 55, 250, 33, 61, 127, 159, 77, 81, 88, 9, 9], 65536), True{}, 1, [72, 101, 108, 108, 111], [9, 9])}
  , T{"its first 8 bytes", got.need(S.ws.read([129, 133, 55, 250, 33, 61, 127, 159], 65536))}
  , T{"one byte", got.need(S.ws.read([129], 65536))}
  , T{"masked ping", got.is(S.ws.read([137, 133, 55, 250, 33, 61, 127, 159, 77, 81, 88], 65536), True{}, 9, [72, 101, 108, 108, 111], [])}
  , T{"unmasked", got.bad(S.ws.read([129, 5, 72, 101, 108, 108, 111], 65536), 1002)}
  , T{"a reserved bit", got.bad(S.ws.read([193, 133, 55, 250, 33, 61, 127, 159, 77, 81, 88], 65536), 1002)}
  , T{"opcode 3", got.bad(S.ws.read([131, 128, 1, 2, 3, 4], 65536), 1002)}
  , T{"a fragmented ping", got.bad(S.ws.read([9, 128, 1, 2, 3, 4], 65536), 1002)}
  , T{"a ping of 126", got.bad(S.ws.read([137, 254, 0, 126], 65536), 1002)}
  , T{"over max", got.bad(S.ws.read([130, 254, 1, 44], 256), 1009)}
  , T{"16-bit length", got.is(S.ws.read(List.append(&2, U32, [130, 254, 1, 44, 0, 0, 0, 0], sevens(300n)), 65536), True{}, 2, sevens(300n), [])}
  , T{"a fragment", got.is(S.ws.read([1, 129, 0, 0, 0, 0, 65], 65536), False{}, 1, [65], [])}
  ]

def count(xs: List<&2, T>, +ok: Nat, +all: Nat, +fails: String) -> String:
  match xs:
    case Nil{}:
      fails ++ "PASS: " ++ Nat.show(ok) ++ " / " ++ Nat.show(all)
    case Con{T{+n, +o}, t}:
      count(t, Bool.pick(Nat, o, Nat.add(ok, 1n), ok), Nat.add(all, 1n), Bool.pick(String, o, fails, fails ++ "FAIL: " ++ n ++ "\n"))

def main() -> IO(Unit):
  IO.print(count(cases(), 0n, 0n, ""))
