import Base
import ../Wire.bend as W
import ../Form.bend as F

# A body's form, printed: bend probe/Form.bend -o form &&
#   ./form FILE CONTENT-TYPE [FILE-CAP]
# each field as name=value (bytes as Latin-1), each file as
# name filename type off size, and what was thrown

def pf.str(bs: List<&2, U32>) -> String:
  W.wr.latin1(bs)

def pf.fields(fs: List<&2, F.fm.Field>) -> String:
  match fs:
    case Nil{}:
      ""
    case Con{F.fm.Field{n, v}, t}:
      "field " ++ pf.str(n) ++ "=" ++ pf.str(v) ++ "\n" ++ pf.fields(t)

def pf.files(fs: List<&2, F.fm.File>) -> String:
  match fs:
    case Nil{}:
      ""
    case Con{F.fm.File{n, fn, ct, +off, +size}, t}:
      "file " ++ pf.str(n) ++ " [" ++ pf.str(fn) ++ "] " ++ pf.str(ct) ++ " " ++ U32.show(off) ++ " " ++ U32.show(size) ++ "\n" ++ pf.files(t)

def pf.show(f: F.fm.Form) -> String:
  match f:
    case F.fm.Form{fields, files, +thrown}:
      pf.fields(fields) ++ pf.files(files) ++ "thrown " ++ U32.show(thrown)

def pf.kind(k: F.fm.Kind) -> String:
  match k:
    case F.fm.Not{}:
      "not"
    case F.fm.Url{}:
      "url"
    case F.fm.Multi{b}:
      "multi [" ++ pf.str(b) ++ "]"

def pf.sized(s: File & Result<&1, &1, U32 & String, U32>) -> IO(U32):
  match s:
    case (f, Done{+n}):
      do IO<U32>:
        File.close(f)
        return n
    case (f, Fail{e}):
      do IO<U32>:
        File.close(f)
        return 0

def pf.size(r: Result<&1, &1, U32 & String, File>) -> IO(U32):
  match r:
    case Fail{e}:
      IO.pure(U32, 0)
    case Done{f}:
      IO.bind(File & Result<&1, &1, U32 & String, U32>, U32, File.size(f), s => pf.sized(s))

def pf.first(fs: List<&2, F.fm.File>) -> Maybe<&2, F.fm.File>:
  match fs:
    case Nil{}:
      None{}
    case Con{x, t}:
      Some{x}

def pf.files.of(f: F.fm.Form) -> List<&2, F.fm.File>:
  match f:
    case F.fm.Form{a, fs, t}:
      fs

def pf.save(+path: String, m: Maybe<&2, F.fm.File>, +out: String) -> IO(Unit):
  match m:
    case None{}:
      IO.print("no file")
    case Some{x}:
      do IO<Unit>:
        t0 : Nat <- IO.now()
        ok : Bool <- F.fm.save(path, x, out)
        t1 : Nat <- IO.now()
        IO.print("saved " ++ Bool.show(ok) ++ " ms " ++ Nat.show(Nat.sub(t1, t0)))

def pf.run(+path: String, +ct: String, +cap: Maybe<&2, U32>, +out: String) -> IO(Unit):
  do IO<Unit>:
    o : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
    +n : U32 <- pf.size(o)
    IO.print("kind " ++ pf.kind(F.fm.kind(F.fm.bytes(ct))))
    t0 : Nat <- IO.now()
    +form : F.fm.Form <- F.fm.parse(path, n, F.fm.kind(F.fm.bytes(ct)), F.fm.opts(cap))
    t1 : Nat <- IO.now()
    IO.print(pf.show(form))
    IO.print_err("ms " ++ Nat.show(Nat.sub(t1, t0)))
    pf.save(path, pf.first(pf.files.of(form)), out)

def pf.start(as: List<String>) -> IO(Unit):
  match as:
    case Con{p, Con{+path, Con{+ct, Nil{}}}}:
      pf.run(path, ct, None{}, "/dev/null")
    case Con{p, Con{+path, Con{+ct, Con{+cap, Con{+out, t}}}}}:
      pf.run(path, ct, U32.read(cap), out)
    case x:
      IO.die(Unit, 1, "form FILE CONTENT-TYPE [CAP]")

def main() -> IO(Unit):
  do IO<Unit>:
    as : List<String> <- IO.args()
    pf.start(as)
