import Base
import ../Wire.bend as W
import ../Form.bend as F

def ps.got(r: File & List<&2, U32>) -> IO(Unit):
  match r:
    case (f, xs):
      do IO<Unit>:
        File.close(f)
        IO.print("occurrences " ++ Nat.show(List.length(&2, U32, xs)))

def ps.opened(r: Result<&1, &1, U32 & String, File>, +n: U32, +b: String) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("no file")
    case Done{f}:
      do IO<Unit>:
        t0 : Nat <- IO.now()
        x : File & List<&2, U32> <- F.fm.scan(f, n, F.fm.bytes("--" ++ b))
        t1 : Nat <- IO.now()
        IO.print_err("scan ms " ++ Nat.show(Nat.sub(t1, t0)))
        ps.got(x)

def ps.start(as: List<String>) -> IO(Unit):
  match as:
    case Con{p, Con{+path, Con{+n, Con{+b, t}}}}:
      do IO<Unit>:
        r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
        ps.opened(r, Maybe.default(&2, U32, U32.read(n), 0), b)
    case x:
      IO.die(Unit, 1, "scan FILE SIZE BOUNDARY")

def main() -> IO(Unit):
  do IO<Unit>:
    as : List<String> <- IO.args()
    ps.start(as)
