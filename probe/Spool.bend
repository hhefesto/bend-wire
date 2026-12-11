import Base
import ../Wire.bend as W
import ../Serve.bend as S

# A server that keeps the body of POST /up on disk (DIR/spool-N, up to
# 1 MiB; more is 413 unread) and answers what it was told: the spool's
# path, whether it failed, the file's size; any other request is read into
# memory and answered with its body's length.
#   bend probe/Spool.bend -o spool && ./spool PORT DIR

def sp.sized(s: File & Result<&1, &1, U32 & String, U32>) -> IO(String):
  match s:
    case (f, Done{+n}):
      do IO<String>:
        File.close(f)
        return U32.show(n)
    case (f, Fail{e}):
      do IO<String>:
        File.close(f)
        return "?"

def sp.size(r: Result<&1, &1, U32 & String, File>) -> IO(String):
  match r:
    case Fail{e}:
      IO.pure(String, "none")
    case Done{f}:
      do IO<String>:
        s : File & Result<&1, &1, U32 & String, U32> <- File.size(f)
        sp.sized(s)

def sp.app.go(+dir: String, +r: W.wr.Req) -> IO(W.wr.Resp):
  do IO<W.wr.Resp>:
    +path : String <- IO.pure(String, W.wr.header(W.wr.req.headers(r), "x-wire-spool"))
    f : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
    n : String <- sp.size(f)
    return W.wr.text(200, "spool=" ++ path ++ " failed=" ++ W.wr.header(W.wr.req.headers(r), "x-wire-spool-failed") ++ " size=" ++ n ++ " body=" ++ Nat.show(List.length(&2, U32, W.wr.req.body(r))) ++ "\n")

def sp.app(dir: String, r: W.wr.Req) -> IO(W.wr.Resp):
  sp.app.go(dir, r)

def sp.pre.at(up: Bool, big: Bool, +dir: String, +n: U32) -> S.wr.Pre:
  match up:
    case True{}:
      S.wr.Spool{dir ++ "/spool-" ++ U32.show(n), Bool.pick(U32, big, 209715200, 1048576), W.wr.text(413, "Payload too large")}
    case False{}:
      S.wr.Read{}

def sp.n(r: Result<&1, &1, U32 & String, U32>) -> U32:
  match r:
    case Done{+n}:
      n
    case Fail{e}:
      0

def sp.pre.go(+dir: String, +r: W.wr.Req) -> IO(S.wr.Pre):
  do IO<S.wr.Pre>:
    n : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
    return sp.pre.at(String.eq(W.wr.req.method(r), "POST") && (String.eq(W.wr.req.raw(r), "/up") || String.eq(W.wr.req.raw(r), "/big")), String.eq(W.wr.req.raw(r), "/big"), dir, sp.n(n))

def sp.pre(dir: String, r: W.wr.Req) -> IO(S.wr.Pre):
  sp.pre.go(dir, r)

def sp.listening(+dir: String, r: Result<&1, &1, U32 & String, Listener>) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.die(Unit, 1, "cannot listen")
    case Done{l}:
      do IO<Unit>:
        l2 : Listener <- S.wr.serve.with(~String, ~sp.app, ~sp.pre, 4000000000n, l, dir, 4000000)
        return Unit{}

def sp.start(as: List<String>) -> IO(Unit):
  match as:
    case Con{p, Con{+n, Con{+d, t}}}:
      do IO<Unit>:
        l : Result<&1, &1, U32 & String, Listener> <- TCP.listen("127.0.0.1", Maybe.default(&2, U32, U32.read(n), 3119))
        sp.listening(d, l)
    case x:
      IO.die(Unit, 1, "spool PORT DIR")

def main() -> IO(Unit):
  do IO<Unit>:
    as : List<String> <- IO.args()
    sp.start(as)
