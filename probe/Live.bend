import Base
import ../Wire.bend as W
import ../Serve.bend as S

# A server with a WebSocket on /tick: "tick 1", "tick 2", ... every 300 ms
# until the client is gone (the producer learns it from Chan.send's
# failure, and says so on stderr), a ping every 2 s. Any other request:
# 200 "plain" (and /tick that is no handshake: 400).
#   bend probe/Live.bend -o live && ./live PORT
# (then: websocat ws://127.0.0.1:PORT/tick)

def lv.app(u: Unit, r: W.wr.Req) -> IO(W.wr.Resp):
  IO.pure(W.wr.Resp, W.wr.text(200, "plain"))

def lv.sent(r: Result<&1, &1, String, Unit>, more: Unit -> IO(Unit)) -> IO(Unit):
  match r:
    case Done{u}:
      more(Unit{})
    case Fail{s}:
      IO.print_err("gone after " ++ s)

# the producer: a tick every 300 ms while the socket takes them
def lv.ticks(fuel: Nat, out: Chan(String), +n: U32) -> IO(Unit):
  match fuel:
    case 0n:
      Chan.close(String, out)
    case 1n+p:
      do IO<Unit>:
        IO.sleep(300)
        +o : Chan(String) <- IO.pure(Chan(String), out)
        r : Result<&1, &1, String, Unit> <- Chan.send(String, o, "tick " ++ U32.show(n))
        lv.sent(r, u => lv.ticks(p, o, U32.add(n, 1)))

def lv.ws(+path: List<&2, String>) -> Bool:
  match path:
    case Con{+a, Nil{}}:
      String.eq(a, "tick")
    case x:
      False{}

def lv.pre.at(ws: Bool) -> IO(S.wr.Pre):
  match ws:
    case False{}:
      IO.pure(S.wr.Pre, S.wr.Read{})
    case True{}:
      do IO<S.wr.Pre>:
        +out : Chan(String) <- Chan.new(String, 16)
        IO.spawn(Unit, lv.ticks(1000n, out, 1))
        return S.wr.Ws{out, 2000}

def lv.pre(u: Unit, r: W.wr.Req) -> IO(S.wr.Pre):
  lv.pre.at(lv.ws(W.wr.req.path(r)))

def lv.listening(r: Result<&1, &1, U32 & String, Listener>) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.die(Unit, 1, "cannot listen")
    case Done{l}:
      do IO<Unit>:
        l2 : Listener <- S.wr.serve.with(~Unit, ~lv.app, ~lv.pre, 4000000000n, l, Unit{}, 4000000)
        return Unit{}

def lv.port(as: List<String>) -> U32:
  match as:
    case Con{p, Con{n, t}}:
      Maybe.default(&2, U32, U32.read(n), 3119)
    case x:
      3119

def main() -> IO(Unit):
  do IO<Unit>:
    as : List<String> <- IO.args()
    l : Result<&1, &1, U32 & String, Listener> <- TCP.listen("127.0.0.1", lv.port(as))
    lv.listening(l)
