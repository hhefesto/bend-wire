import Base
import ./Wire.bend as W
import ./Ws.bend as Ws

# Serve: Wire's requests and responses on TCP (warp's job). A connection
# is a computation of its own (IO.spawn), so one that waits holds no other;
# on it, requests are read one after another (keep-alive, pipelined ones
# too: what follows a body is the next request's bytes), each answered by
# the application before the next is read.
#
# The one effect Base lacks (effs/wire.c) is the peer's address, so this
# file checks with SOME PROOFS FAIL; the laws are in files that import only
# Wire.bend.
#
# Every def is prefixed `wr.` (a program's defs share one namespace).

# the peer's address ("127.0.0.1"; an IPv4 one inside IPv6 as IPv4), "" none
def wr.peer(sock: Socket) -> IO(Socket & String):
  import "./effs/wire.c"

# Reading
# -------

def wr.s.fed(sock: Socket, c: W.wr.Cut, more: Socket -> W.wr.Cut -> IO(Socket & W.wr.Cut)) -> IO(Socket & W.wr.Cut):
  match c:
    case W.wr.More{rev, +seen}:
      more(sock, W.wr.More{rev, seen})
    case W.wr.Head{h, rest}:
      IO.pure(Socket & W.wr.Cut, (sock, W.wr.Head{h, rest}))

def wr.s.piece(sock: Socket, m: Maybe<&1, List<&2, U32>>, c: W.wr.Cut, more: Socket -> W.wr.Cut -> IO(Socket & W.wr.Cut)) -> IO(Socket & W.wr.Cut):
  match m:
    case None{}:
      IO.pure(Socket & W.wr.Cut, (sock, c))
    case Some{bs}:
      wr.s.fed(sock, W.wr.feed(c, bs), more)

def wr.s.got(r: Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, c: W.wr.Cut, more: Socket -> W.wr.Cut -> IO(Socket & W.wr.Cut)) -> IO(Socket & W.wr.Cut):
  match r:
    case (sock, Fail{e}):
      IO.pure(Socket & W.wr.Cut, (sock, c))
    case (sock, Done{m}):
      wr.s.piece(sock, m, c, more)

def wr.s.more(sock: Socket, c: W.wr.Cut, more: Socket -> W.wr.Cut -> IO(Socket & W.wr.Cut)) -> IO(Socket & W.wr.Cut):
  match c:
    case W.wr.Head{h, rest}:
      IO.pure(Socket & W.wr.Cut, (sock, W.wr.Head{h, rest}))
    case W.wr.More{rev, +seen}:
      do IO<Socket & W.wr.Cut>:
        r : Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>> <- TCP.recv_bytes(sock, 65536)
        wr.s.got(r, W.wr.More{rev, seen}, more)

# the head, in at most `fuel` pieces (a closed or failed connection ends the
# read where it is)
def wr.s.head(fuel: Nat, sock: Socket, c: W.wr.Cut) -> IO(Socket & W.wr.Cut):
  match fuel:
    case 0n:
      IO.pure(Socket & W.wr.Cut, (sock, c))
    case 1n+p:
      wr.s.more(sock, c, s => c2 => wr.s.head(p, s, c2))

# The body: `want` bytes, in pieces kept as they came (reversed) and
# counted, then joined once.
def wr.s.join(ps: List<&2, List<&2, U32>>, acc: List<&2, U32>) -> List<&2, U32>:
  match ps:
    case Nil{}:
      acc
    case Con{p, t}:
      wr.s.join(t, List.append(&2, U32, p, acc))

def wr.s.len(bs: List<&2, U32>, +n: U32) -> U32:
  match bs:
    case Nil{}:
      n
    case Con{b, t}:
      wr.s.len(t, (n + 1 : U32))

def wr.s.body.piece(sock: Socket, m: Maybe<&1, List<&2, U32>>, +have: U32, ps: List<&2, List<&2, U32>>, more: Socket -> U32 -> List<&2, List<&2, U32>> -> IO(Socket & List<&2, U32>)) -> IO(Socket & List<&2, U32>):
  match m:
    case None{}:
      IO.pure(Socket & List<&2, U32>, (sock, wr.s.join(ps, [])))
    case Some{+bs}:
      more(sock, wr.s.len(bs, have), bs <> ps)

def wr.s.body.got(r: Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, +have: U32, ps: List<&2, List<&2, U32>>, more: Socket -> U32 -> List<&2, List<&2, U32>> -> IO(Socket & List<&2, U32>)) -> IO(Socket & List<&2, U32>):
  match r:
    case (sock, Fail{e}):
      IO.pure(Socket & List<&2, U32>, (sock, wr.s.join(ps, [])))
    case (sock, Done{m}):
      wr.s.body.piece(sock, m, have, ps, more)

def wr.s.body.at(enough: Bool, sock: Socket, +have: U32, ps: List<&2, List<&2, U32>>, more: Socket -> U32 -> List<&2, List<&2, U32>> -> IO(Socket & List<&2, U32>)) -> IO(Socket & List<&2, U32>):
  match enough:
    case True{}:
      IO.pure(Socket & List<&2, U32>, (sock, wr.s.join(ps, [])))
    case False{}:
      do IO<Socket & List<&2, U32>>:
        r : Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>> <- TCP.recv_bytes(sock, 65536)
        wr.s.body.got(r, have, ps, more)

def wr.s.body(fuel: Nat, sock: Socket, +want: U32, +have: U32, ps: List<&2, List<&2, U32>>) -> IO(Socket & List<&2, U32>):
  match fuel:
    case 0n:
      IO.pure(Socket & List<&2, U32>, (sock, wr.s.join(ps, [])))
    case 1n+p:
      wr.s.body.at(U32.is_ge(have, want), sock, have, ps, s => h => qs => wr.s.body(p, s, want, h, qs))

# Writing
# -------

def wr.s.sock(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>) -> Socket:
  match r:
    case (s, x):
      s

def wr.s.file.sent(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, f: File, more: Socket -> File -> IO(Socket & File)) -> IO(Socket & File):
  match r:
    case (s, Done{u}):
      more(s, f)
    case (s, Fail{e}):
      IO.pure(Socket & File, (s, f))

def wr.s.file.bytes(sock: Socket, f: File, bs: List<&2, U32>, more: Socket -> File -> IO(Socket & File)) -> IO(Socket & File):
  match bs:
    case Nil{}:
      IO.pure(Socket & File, (sock, f))
    case Con{b, t}:
      do IO<Socket & File>:
        r : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send_bytes(sock, b <> t)
        wr.s.file.sent(r, f, more)

def wr.s.file.got(sock: Socket, r: File & Result<&1, &1, U32 & String, List<&2, U32>>, more: Socket -> File -> IO(Socket & File)) -> IO(Socket & File):
  match r:
    case (f, Fail{e}):
      IO.pure(Socket & File, (sock, f))
    case (f, Done{bs}):
      wr.s.file.bytes(sock, f, bs, more)

def wr.s.file.more(done: Bool, sock: Socket, f: File, +off: U32, +left: U32, more: Socket -> File -> IO(Socket & File)) -> IO(Socket & File):
  match done:
    case True{}:
      IO.pure(Socket & File, (sock, f))
    case False{}:
      do IO<Socket & File>:
        r : File & Result<&1, &1, U32 & String, List<&2, U32>> <- File.read_at(f, off, U32.min(left, 65536))
        wr.s.file.got(sock, r, more)

# `left` bytes of a file from `off`, sent in pieces of 64 KB
def wr.s.file.piece(fuel: Nat, sock: Socket, f: File, +off: U32, +left: U32) -> IO(Socket & File):
  match fuel:
    case 0n:
      IO.pure(Socket & File, (sock, f))
    case 1n+p:
      wr.s.file.more(U32.is_eq(left, 0), sock, f, off, left,
        s => g => wr.s.file.piece(p, s, g, (off + U32.min(left, 65536) : U32), (left - U32.min(left, 65536) : U32)))

def wr.s.file.close(r: Socket & File) -> IO(Socket):
  match r:
    case (s, f):
      do IO<Socket>:
        File.close(f)
        return s

def wr.s.file.open(sock: Socket, +off: U32, +n: U32, r: Result<&1, &1, U32 & String, File>) -> IO(Socket):
  match r:
    case Fail{e}:
      IO.pure(Socket, sock)
    case Done{f}:
      do IO<Socket>:
        r2 : Socket & File <- wr.s.file.piece(65536n, sock, f, off, n)
        wr.s.file.close(r2)

# The head and a file's first piece go out in one write, so the head is not
# a small segment alone: Nagle's algorithm holds the next write's last
# segment until the head is acknowledged, and the peer's delayed ACK waits
# about 40 ms (TCP_NODELAY would need a call Base lacks).
def wr.s.file.head(sock: Socket, +head: String, +off: U32, +n: U32, r: File & Result<&1, &1, U32 & String, List<&2, U32>>) -> IO(Socket):
  match r:
    case (f, Fail{e}):
      do IO<Socket>:
        s : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send(sock, head)
        wr.s.file.close((wr.s.sock(s), f))
    case (f, Done{bs}):
      do IO<Socket>:
        s : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send_bytes(sock, List.append(&2, U32, W.wr.utf8.of(head), bs))
        r2 : Socket & File <- wr.s.file.piece(65536n, wr.s.sock(s), f, (off + U32.min(n, 65536) : U32), (n - U32.min(n, 65536) : U32))
        wr.s.file.close(r2)

def wr.s.file.first(sock: Socket, +head: String, +off: U32, +n: U32, r: Result<&1, &1, U32 & String, File>) -> IO(Socket):
  match r:
    case Fail{e}:
      do IO<Socket>:
        s : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send(sock, head)
        return wr.s.sock(s)
    case Done{f}:
      do IO<Socket>:
        r2 : File & Result<&1, &1, U32 & String, List<&2, U32>> <- File.read_at(f, off, U32.min(n, 65536))
        wr.s.file.head(sock, head, off, n, r2)

def wr.s.parts(sock: Socket, +head: String, bare: Bool, b: W.wr.Body) -> IO(Socket):
  match bare b:
    case True{} x:
      do IO<Socket>:
        r : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send(sock, head)
        return wr.s.sock(r)
    case False{} W.wr.Text{s}:
      do IO<Socket>:
        r : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send(sock, head ++ s)
        return wr.s.sock(r)
    case False{} W.wr.Bytes{bs}:
      do IO<Socket>:
        r : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send_bytes(sock, List.append(&2, U32, W.wr.utf8.of(head), bs))
        return wr.s.sock(r)
    case False{} W.wr.File{path, +off, +n}:
      do IO<Socket>:
        f : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
        wr.s.file.first(sock, head, off, n, f)

def wr.s.sized(sock: Socket, +st: U32, hs: List<&2, W.wr.H>, bn: W.wr.Body & U32, +keep: Bool, bare: Bool) -> IO(Socket):
  match bn:
    case (b, +n):
      wr.s.parts(sock, W.wr.head(st, hs, n, keep), bare, b)

# a response sent (bare: its head only, as to HEAD)
def wr.s.send(sock: Socket, r: W.wr.Resp, +keep: Bool, bare: Bool) -> IO(Socket):
  match r:
    case W.wr.Resp{+st, hs, b}:
      wr.s.sized(sock, st, hs, W.wr.body.len(b), keep, bare)

# A connection
# ------------

def wr.s.answered(sock: Socket, r: W.wr.Resp, +keep: Bool, +bare: Bool, rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match keep:
    case True{}:
      do IO<Socket>:
        s : Socket <- wr.s.send(sock, r, True{}, bare)
        more(s, W.wr.cut(rest, [], 0))
    case False{}:
      wr.s.send(sock, r, False{}, bare)

def wr.s.split.then(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, req: W.wr.Req, +peer: String, sock: Socket, +keep: Bool, +bare: Bool, br: List<&2, U32> & List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match br:
    case (body, rest):
      do IO<Socket>:
        resp : W.wr.Resp <- app(env, W.wr.req.with(req, body, peer))
        wr.s.answered(sock, resp, keep, bare, rest, more)

def wr.s.bodied(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, req: W.wr.Req, +want: U32, +peer: String, r: Socket & List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match req r:
    case W.wr.Req{+m, +v, +p, +raw, +q, +hs, +b, +x} Tuple{sock, bs}:
      wr.s.split.then(~E, ~app, ~pre, env, W.wr.Req{m, v, p, raw, q, hs, b, x}, peer, sock, W.wr.keep(v, hs), String.eq(m, "HEAD"), W.wr.split(U32.to_nat(want), bs), more)

def wr.s.toolong(sock: Socket) -> IO(Socket):
  wr.s.send(sock, W.wr.json(413, "{\"replyOk\":false,\"replySays\":\"it is too large\"}"), False{}, False{})

def wr.s.reqlen(+req: W.wr.Req) -> U32:
  match req:
    case W.wr.Req{m, v, p, raw, q, +hs, b, x}:
      W.wr.length(hs)

def wr.s.read.at(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), big: Bool, +env: E, +peer: String, sock: Socket, +req: W.wr.Req, +want: U32, +rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match big:
    case True{}:
      wr.s.toolong(sock)
    case False{}:
      do IO<Socket>:
        r : Socket & List<&2, U32> <- wr.s.body(4096n, sock, want, wr.s.len(rest, 0), [rest])
        wr.s.bodied(~E, ~app, ~pre, env, req, want, peer, r, more)

# A body kept on disk
# -------------------
#
# What a request's body is, before it is read, is the application's to say
# (`wr.Pre`): read into memory (up to the server's `max`), or answered at
# once and never read (then the connection ends, since its bytes were never
# read), or written to a file (`wr.Spool`): a body up to `cap` bytes goes
# to `path` (made new: one already there is no spool), piece by piece as it
# comes, so it is never in memory whole; one over `cap` is answered `over`,
# unread. The application is then asked with the body's place in the
# request's headers, `x-wire-spool: PATH` (and `x-wire-spool-failed: 1`
# when the file could not be made or written, or the connection ended
# before the body did), and an empty body; headers of those names the
# client sent are dropped. The file is the application's: it removes it.

type wr.Pre is Data:
  wr.Read{}
  wr.Answer{resp: W.wr.Resp}
  wr.Spool{path: String, cap: U32, over: W.wr.Resp}
  wr.Ws{out: Chan(String), ping: U32}

# what wr.serve's `pre` says, as a wr.Pre
def wr.pre.of(m: Maybe<&2, W.wr.Resp>) -> wr.Pre:
  match m:
    case None{}:
      wr.Read{}
    case Some{r}:
      wr.Answer{r}

# the spool's end: the connection, the file (None: it was not made), whether
# every write went, whether the whole body came, and the bytes that
# followed it (the next request's)
type wr.Sp is Type:
  wr.Sp{sock: Socket, file: Maybe<&1, File>, wrote: Bool, whole: Bool, rest: List<&2, U32>}

def wr.s.sp.done(sock: Socket, f: Maybe<&1, File>, +wrote: Bool, +whole: Bool, rest: List<&2, U32>) -> IO(wr.Sp):
  IO.pure(wr.Sp, wr.Sp{sock, f, wrote, whole, rest})

def wr.s.sp.wrote(r: File & Result<&1, &1, U32 & String, Unit>, more: Maybe<&1, File> -> Bool -> IO(wr.Sp)) -> IO(wr.Sp):
  match r:
    case (f, Done{u}):
      more(Some{f}, True{})
    case (f, Fail{e}):
      more(Some{f}, False{})

# bytes written when there is a file and nothing failed yet
def wr.s.sp.write(f: Maybe<&1, File>, +wrote: Bool, bs: List<&2, U32>, more: Maybe<&1, File> -> Bool -> IO(wr.Sp)) -> IO(wr.Sp):
  match f wrote:
    case Some{g} True{}:
      do IO<wr.Sp>:
        r : File & Result<&1, &1, U32 & String, Unit> <- File.write_bytes(g, bs)
        wr.s.sp.wrote(r, more)
    case g w:
      more(g, False{})

# The loop's next turn: the connection, the file, whether every write went,
# the bytes still to come, the piece in hand
def wr.s.sp.K() -> Type:
  Socket -> Maybe<&1, File> -> Bool -> U32 -> List<&2, U32> -> IO(wr.Sp)

def wr.s.sp.recv(r: Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, f: Maybe<&1, File>, +wrote: Bool, +left: U32, more: wr.s.sp.K()) -> IO(wr.Sp):
  match r:
    case (sock, Done{Some{bs}}):
      more(sock, f, wrote, left, bs)
    case (sock, x):
      wr.s.sp.done(sock, f, wrote, False{}, [])

def wr.s.sp.next.at(none: Bool, +left: U32, sock: Socket, f: Maybe<&1, File>, +wrote: Bool, more: wr.s.sp.K()) -> IO(wr.Sp):
  match none:
    case True{}:
      wr.s.sp.done(sock, f, wrote, True{}, [])
    case False{}:
      do IO<wr.Sp>:
        r : Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>> <- TCP.recv_bytes(sock, U32.min(left, 65536))
        wr.s.sp.recv(r, f, wrote, left, more)

# a piece wholly the body's: written, then the next one asked for
def wr.s.sp.all(sock: Socket, f: Maybe<&1, File>, +wrote: Bool, +left: U32, bs: List<&2, U32>, more: wr.s.sp.K()) -> IO(wr.Sp):
  wr.s.sp.write(f, wrote, bs, g => w => wr.s.sp.next.at(U32.is_eq(left, 0), left, sock, g, w, more))

# a piece that ends the body and begins what follows it
def wr.s.sp.end(sock: Socket, f: Maybe<&1, File>, +wrote: Bool, cut: List<&2, U32> & List<&2, U32>) -> IO(wr.Sp):
  match cut:
    case (mine, rest):
      wr.s.sp.write(f, wrote, mine, g => w => wr.s.sp.done(sock, g, w, True{}, rest))

def wr.s.sp.at(over: Bool, sock: Socket, f: Maybe<&1, File>, +wrote: Bool, +left: U32, +n: U32, bs: List<&2, U32>, more: wr.s.sp.K()) -> IO(wr.Sp):
  match over:
    case True{}:
      wr.s.sp.end(sock, f, wrote, W.wr.split(U32.to_nat(left), bs))
    case False{}:
      wr.s.sp.all(sock, f, wrote, (left - n : U32), bs, more)

def wr.s.sp.sized(sock: Socket, f: Maybe<&1, File>, +wrote: Bool, +left: U32, +n: U32, bs: List<&2, U32>, more: wr.s.sp.K()) -> IO(wr.Sp):
  wr.s.sp.at(U32.is_gt(n, left), sock, f, wrote, left, n, bs, more)

# `left` bytes of the body still to come, `bs` the piece in hand, in at
# most `fuel` pieces
def wr.s.sp.go(fuel: Nat, sock: Socket, f: Maybe<&1, File>, +wrote: Bool, +left: U32, +bs: List<&2, U32>) -> IO(wr.Sp):
  match fuel:
    case 0n:
      wr.s.sp.done(sock, f, wrote, False{}, [])
    case 1n+p:
      wr.s.sp.sized(sock, f, wrote, left, wr.s.len(bs, 0), bs, s => g => w => l => cs => wr.s.sp.go(p, s, g, w, l, cs))

def wr.s.sp.opened(sock: Socket, r: Result<&1, &1, U32 & String, File>, +want: U32, rest: List<&2, U32>) -> IO(wr.Sp):
  match r:
    case Done{f}:
      wr.s.sp.go(4000000000n, sock, Some{f}, True{}, want, rest)
    case Fail{e}:
      wr.s.sp.go(4000000000n, sock, None{}, False{}, want, rest)

def wr.s.sp.close(f: Maybe<&1, File>) -> IO(Unit):
  match f:
    case Some{g}:
      File.close(g)
    case None{}:
      IO.pure(Unit, Unit{})

def wr.s.unspool.at(drop: Bool, h: W.wr.H, t: List<&2, W.wr.H>) -> List<&2, W.wr.H>:
  match drop:
    case True{}:
      t
    case False{}:
      h <> t

# the client's own x-wire-spool headers dropped
def wr.s.unspool(hs: List<&2, W.wr.H>) -> List<&2, W.wr.H>:
  match hs:
    case Nil{}:
      []
    case Con{W.wr.H{+n, +v}, t}:
      wr.s.unspool.at(String.starts_with(n, "x-wire-spool"), W.wr.H{n, v}, wr.s.unspool(t))

# keep-alive, as the request asks
def wr.s.keep.of(+req: W.wr.Req) -> Bool:
  match req:
    case W.wr.Req{m, +v, p, raw, q, +hs, b, x}:
      W.wr.keep(v, hs)

def wr.s.spool.hs(hs: List<&2, W.wr.H>, path: String, ok: Bool) -> List<&2, W.wr.H>:
  List.append(&2, W.wr.H, wr.s.unspool(hs), W.wr.H{"x-wire-spool", path} <> Bool.pick(List<&2, W.wr.H>, ok, [], [W.wr.H{"x-wire-spool-failed", "1"}]))

def wr.s.spool.req(req: W.wr.Req, path: String, ok: Bool, +peer: String) -> W.wr.Req:
  match req:
    case W.wr.Req{m, v, p, raw, q, hs, b, x}:
      W.wr.req.with(W.wr.Req{m, v, p, raw, q, wr.s.spool.hs(hs, path, ok), [], x}, [], peer)

def wr.s.spooled(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), +env: E, +req: W.wr.Req, +path: String, +peer: String, sp: wr.Sp, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match sp:
    case wr.Sp{sock, f, +wrote, +whole, rest}:
      do IO<Socket>:
        wr.s.sp.close(f)
        resp : W.wr.Resp <- app(env, wr.s.spool.req(req, path, wrote && whole, peer))
        wr.s.answered(sock, resp, wr.s.keep.of(req) && whole, String.eq(W.wr.req.method(req), "HEAD"), rest, more)

def wr.s.spool.at(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), big: Bool, over: W.wr.Resp, +path: String, +env: E, +peer: String, sock: Socket, +req: W.wr.Req, +want: U32, +rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match big:
    case True{}:
      wr.s.send(sock, over, False{}, String.eq(W.wr.req.method(req), "HEAD"))
    case False{}:
      do IO<Socket>:
        f : Result<&1, &1, U32 & String, File> <- File.open(path, "x")
        sp : wr.Sp <- wr.s.sp.opened(sock, f, want, rest)
        wr.s.spooled(~E, ~app, env, req, path, peer, sp, more)

# A WebSocket
# -----------
#
# `pre` says wr.Ws{out, ping} of a request it takes for a WebSocket's
# opening handshake (RFC 6455; Ws.bend reads it). Not one (no upgrade, no
# key, another version, not a GET): 400, and `out` closed. One: 101, and
# the connection is the channel's from then on: each String the
# application sends on `out` goes out as a text frame, at once; a ping
# goes out every `ping` ms; what the client sends is read (at most a
# second after it comes): its ping answered with a pong, its close with a
# close, and then the end; its other frames dropped; a frame no client
# sends (unmasked, a reserved bit or opcode, over 64 KB) closed with 1002
# or 1009. The application closing `out` closes the socket (1000). When
# the socket ends, whatever ends it, `out` is closed: the application's
# next Chan.send on it fails, which is how it learns the client is gone.

def wr.s.ws.end(sock: Socket, out: Chan(String)) -> IO(Socket):
  do IO<Socket>:
    Chan.close(String, out)
    return sock

def wr.s.ws.sent(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, out: Chan(String), more: Socket -> IO(Socket)) -> IO(Socket):
  match r:
    case (s, Done{u}):
      more(s)
    case (s, Fail{e}):
      wr.s.ws.end(s, out)

# bytes sent, then `more`; the end when they cannot be
def wr.s.ws.send(sock: Socket, bs: List<&2, U32>, +out: Chan(String), more: Socket -> IO(Socket)) -> IO(Socket):
  IO.bind(Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, Socket, TCP.send_bytes(sock, bs), r => wr.s.ws.sent(r, out, more))

# the close sent (a code), then the end
def wr.s.ws.bye(sock: Socket, +code: List<&2, U32>, +out: Chan(String)) -> IO(Socket):
  wr.s.ws.send(sock, Ws.ws.frame(Ws.ws.op.close(), code), out, s => wr.s.ws.end(s, out))

def wr.s.ws.code(+n: U32) -> List<&2, U32>:
  [U32.shrn(n, 8n), U32.and(n, 255)]

# a client's ping answered with its data; another frame dropped
def wr.s.ws.ping.at(ping: Bool, sock: Socket, +data: List<&2, U32>, +out: Chan(String), next: Socket -> IO(Socket)) -> IO(Socket):
  match ping:
    case True{}:
      wr.s.ws.send(sock, Ws.ws.frame(Ws.ws.op.pong(), data), out, next)
    case False{}:
      next(sock)

# a client's close answered (with its code: the first two bytes of its
# data, or none), then the end
def wr.s.ws.frame.at(close: Bool, sock: Socket, +op: U32, +data: List<&2, U32>, +out: Chan(String), next: Socket -> IO(Socket)) -> IO(Socket):
  match close:
    case True{}:
      wr.s.ws.bye(sock, List.take(&2, U32, data, 2n), out)
    case False{}:
      wr.s.ws.ping.at(U32.is_eq(op, Ws.ws.op.ping()), sock, data, out, next)

# a frame read from `bs`: dealt with, then `again` on what follows it; not
# whole yet: `more` with the bytes; one no client sends: closed
def wr.s.ws.frames.at(sock: Socket, +bs: List<&2, U32>, g: Ws.ws.Got, +out: Chan(String), more: Socket -> List<&2, U32> -> IO(Socket), again: Socket -> List<&2, U32> -> (Socket -> List<&2, U32> -> IO(Socket)) -> IO(Socket)) -> IO(Socket):
  match g:
    case Ws.ws.Need{}:
      more(sock, bs)
    case Ws.ws.Bad{+code}:
      wr.s.ws.bye(sock, wr.s.ws.code(code), out)
    case Ws.ws.Frame{fin, +op, data, +rest}:
      wr.s.ws.frame.at(U32.is_eq(op, Ws.ws.op.close()), sock, op, data, out, s => again(s, rest, more))

# the frames in `bs`, at most `fuel` of them, then `more` with the rest
def wr.s.ws.frames(fuel: Nat, sock: Socket, +bs: List<&2, U32>, +out: Chan(String), more: Socket -> List<&2, U32> -> IO(Socket)) -> IO(Socket):
  match fuel:
    case 0n:
      more(sock, bs)
    case 1n+p:
      wr.s.ws.frames.at(sock, bs, Ws.ws.read(bs, 65536), out, more, s => r => m => wr.s.ws.frames(p, s, r, out, m))

# what the application sent: a text frame; `out` closed: a close (1000)
# and the end; nothing within the wait: on
def wr.s.ws.out(g: Poll<&1, &1, Maybe<&1, String>, Unit>, sock: Socket, +out: Chan(String), next: Socket -> IO(Socket)) -> IO(Socket):
  match g:
    case Ready{Some{text}}:
      wr.s.ws.send(sock, Ws.ws.text(text), out, next)
    case Ready{None{}}:
      wr.s.ws.bye(sock, wr.s.ws.code(1000), out)
    case Wait{u}:
      next(sock)

# what the client sent: its frames; the socket's end, or a failure: the end
def wr.s.ws.in(r: Socket & Poll<&1, &1, Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, Unit>, +out: Chan(String), +buf: List<&2, U32>, next: Socket -> List<&2, U32> -> IO(Socket)) -> IO(Socket):
  match r:
    case (s, Ready{Done{Some{bs}}}):
      wr.s.ws.frames(64n, s, List.append(&2, U32, buf, bs), out, next)
    case (s, Ready{Done{None{}}}):
      wr.s.ws.end(s, out)
    case (s, Ready{Fail{e}}):
      wr.s.ws.end(s, out)
    case (s, Wait{u}):
      next(s, buf)

# a ping when `ping` ms have gone since the last
def wr.s.ws.tick.at(due: Bool, sock: Socket, +out: Chan(String), +now: Nat, +last: Nat, next: Socket -> Nat -> IO(Socket)) -> IO(Socket):
  match due:
    case True{}:
      wr.s.ws.send(sock, Ws.ws.frame(Ws.ws.op.ping(), []), out, s => next(s, now))
    case False{}:
      next(sock, last)

# one turn after the application's channel was looked at: the socket read
# (not waiting), the ping's time looked at, then `again`
def wr.s.ws.step(sock: Socket, +out: Chan(String), +ping: U32, +last: Nat, +buf: List<&2, U32>, again: Socket -> Nat -> List<&2, U32> -> IO(Socket)) -> IO(Socket):
  do IO<Socket>:
    r : Socket & Poll<&1, &1, Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, Unit> <- TCP.try_recv_bytes(sock, 65536, 0)
    wr.s.ws.in(r, out, buf, s => b => IO.bind(Nat, Socket, IO.now(), +now => wr.s.ws.tick.at(Nat.is_ge(Nat.sub(now, last), U32.to_nat(ping)), s, out, now, last, s2 => l => again(s2, l, b))))

# a turn: the application's channel waited on for a second at most, then
# the step; at most `fuel` turns (Bend's loops end: 4e9 seconds and more)
def wr.s.ws.loop(fuel: Nat, sock: Socket, +out: Chan(String), +ping: U32, +last: Nat, +buf: List<&2, U32>) -> IO(Socket):
  match fuel:
    case 0n:
      wr.s.ws.bye(sock, wr.s.ws.code(1001), out)
    case 1n+p:
      do IO<Socket>:
        g : Poll<&1, &1, Maybe<&1, String>, Unit> <- Chan.try_recv(String, out, 1000)
        wr.s.ws.out(g, sock, out, s => wr.s.ws.step(s, out, ping, last, buf, s2 => l => b => wr.s.ws.loop(p, s2, out, ping, l, b)))

def wr.s.ws.opened(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, +out: Chan(String), +ping: U32, +rest: List<&2, U32>) -> IO(Socket):
  match r:
    case (s, Done{u}):
      do IO<Socket>:
        now : Nat <- IO.now()
        wr.s.ws.frames(64n, s, rest, out, s2 => b => wr.s.ws.loop(4000000000n, s2, out, ping, now, b))
    case (s, Fail{e}):
      wr.s.ws.end(s, out)

# the handshake answered: 101, then the loop (the bytes after the head:
# the client's first frames); not one: 400
def wr.s.ws.open(sock: Socket, m: Maybe<&2, String>, +out: Chan(String), +ping: U32, +rest: List<&2, U32>) -> IO(Socket):
  match m:
    case None{}:
      do IO<Socket>:
        Chan.close(String, out)
        wr.s.send(sock, W.wr.text(400, "that is no WebSocket handshake"), False{}, False{})
    case Some{+key}:
      do IO<Socket>:
        r : Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit> <- TCP.send(sock, Ws.ws.opened(key))
        wr.s.ws.opened(r, out, ping, rest)

# answered before its body is read (the application's `pre` said so: a
# refusal, as a middleware that will not read a body), then the connection
# ends, since the body was never read; or its body kept on disk; or read
def wr.s.read.pre(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), m: wr.Pre, +env: E, +max: U32, +peer: String, sock: Socket, +req: W.wr.Req, +want: U32, +rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match m:
    case wr.Answer{r}:
      wr.s.send(sock, r, False{}, String.eq(W.wr.req.method(req), "HEAD"))
    case wr.Spool{path, +cap, over}:
      wr.s.spool.at(~E, ~app, U32.is_gt(want, cap), over, path, env, peer, sock, req, want, rest, more)
    case wr.Read{}:
      wr.s.read.at(~E, ~app, ~pre, U32.is_gt(want, max), env, peer, sock, req, want, rest, more)
    case wr.Ws{out, +ping}:
      wr.s.ws.open(sock, Ws.ws.key(req), out, ping, rest)

def wr.s.read.len(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, +max: U32, +peer: String, sock: Socket, +req: W.wr.Req, +want: U32, +rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  do IO<Socket>:
    m : wr.Pre <- pre(env, req)
    wr.s.read.pre(~E, ~app, ~pre, m, env, max, peer, sock, req, want, rest, more)

def wr.s.read(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, +max: U32, +peer: String, sock: Socket, m: Maybe<&2, W.wr.Req>, +rest: List<&2, U32>, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match m:
    case None{}:
      wr.s.send(sock, W.wr.text(400, "that is no request"), False{}, False{})
    case Some{+req}:
      wr.s.read.len(~E, ~app, ~pre, env, max, peer, sock, req, wr.s.reqlen(req), rest, more)

def wr.s.headed(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, +max: U32, +peer: String, r: Socket & W.wr.Cut, more: Socket -> W.wr.Cut -> IO(Socket)) -> IO(Socket):
  match r:
    case (sock, W.wr.More{rev, seen}):
      IO.pure(Socket, sock)
    case (sock, W.wr.Head{+h, +rest}):
      wr.s.read(~E, ~app, ~pre, env, max, peer, sock, W.wr.req(h), rest, more)

# the requests of a connection, at most `fuel` of them
def wr.s.conn(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), fuel: Nat, sock: Socket, c: W.wr.Cut, +env: E, +max: U32, +peer: String) -> IO(Socket):
  match fuel:
    case 0n:
      IO.pure(Socket, sock)
    case 1n+p:
      do IO<Socket>:
        r : Socket & W.wr.Cut <- wr.s.head(64n, sock, c)
        wr.s.headed(~E, ~app, ~pre, env, max, peer, r, s => c2 => wr.s.conn(~E, ~app, ~pre, p, s, c2, env, max, peer))

def wr.s.peered(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, +max: U32, r: Socket & String) -> IO(Unit):
  match r:
    case (sock, +peer):
      do IO<Unit>:
        s : Socket <- wr.s.conn(~E, ~app, ~pre, 1000000n, sock, W.wr.More{[], 0}, env, max, peer)
        Socket.close(s)

def wr.s.one(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), +env: E, +max: U32, sock: Socket) -> IO(Unit):
  do IO<Unit>:
    r : Socket & String <- wr.peer(sock)
    wr.s.peered(~E, ~app, ~pre, env, max, r)

# The listener
# ------------

def wr.s.accepted(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), l: Listener, +env: E, +max: U32, r: Result<&1, &1, U32 & String, Socket>, more: Listener -> IO(Listener)) -> IO(Listener):
  match r:
    case Fail{e}:
      more(l)
    case Done{sock}:
      do IO<Listener>:
        IO.spawn(Unit, wr.s.one(~E, ~app, ~pre, env, max, sock))
        more(l)

def wr.s.accept(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), r: Listener & Result<&1, &1, U32 & String, Socket>, +env: E, +max: U32, more: Listener -> IO(Listener)) -> IO(Listener):
  match r:
    case (l, res):
      wr.s.accepted(~E, ~app, ~pre, l, env, max, res, more)

# connections, one after another, `fuel` of them (Bend's loops end; a
# server's counts down what the world sends it); max: the longest body read
# into memory; pre: what the application says of a request before its body
# is read (wr.Pre: read it, answer it unread, or keep it on disk)
def wr.serve.with(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> IO(wr.Pre), fuel: Nat, l: Listener, +env: E, +max: U32) -> IO(Listener):
  match fuel:
    case 0n:
      IO.pure(Listener, l)
    case 1n+p:
      do IO<Listener>:
        r : Listener & Result<&1, &1, U32 & String, Socket> <- TCP.accept(l)
        wr.s.accept(~E, ~app, ~pre, r, env, max, l2 => wr.serve.with(~E, ~app, ~pre, p, l2, env, max))

# the same, `pre` saying only what is answered before a body is read
# (None: read it, then ask app)
def wr.serve(~E: Data, ~app: E -> W.wr.Req -> IO(W.wr.Resp), ~pre: E -> W.wr.Req -> Maybe<&2, W.wr.Resp>, fuel: Nat, l: Listener, +env: E, +max: U32) -> IO(Listener):
  wr.serve.with(~E, ~app, ~(e => r => IO.pure(wr.Pre, wr.pre.of(pre(e, r)))), fuel, l, env, max)
