import Base
import ../Url.bend as U

# Url.bend against worked values: http-types/Data.Text's answers for a
# segment's %-encoding and strict decoding, an id's digits, a query's
# fields, a route table's first fit; mailto: links (RFC 6068) and
# e-mail addresses as <input type=email> takes them; the file name of a
# Content-Disposition header (dispositionFileName's).   bend probe/Url.bend

type T is Data:
  T{+name: String, +ok: Bool}

def m.eq(a: Maybe<&2, String>, b: Maybe<&2, String>) -> Bool:
  match a b:
    case Some{+x} Some{+y}:
      String.eq(x, y)
    case None{} None{}:
      True{}
    case x y:
      False{}

def enc(+s: String, +want: String) -> T:
  T{"enc " ++ s, String.eq(U.url.enc(s), want)}

def comp(+s: String, +want: String) -> T:
  T{"comp " ++ s, String.eq(U.url.enc.component(s), want)}

def mailto(+to: String, +s: String, +b: String, +want: String) -> T:
  T{"mailto " ++ to ++ " " ++ s, String.eq(U.url.mailto(to, s, b), want)}

def email(+s: String, want: Bool) -> T:
  T{"email " ++ s, Bool.not(Bool.xor(U.url.email.valid(s), want))}

def disp(+h: String, +want: Maybe<&2, String>) -> T:
  T{"disposition " ++ h, m.eq(U.url.disposition(h), want)}

def dec(+s: String, +want: Maybe<&2, String>) -> T:
  T{"dec " ++ s, m.eq(U.url.dec(s), want)}

def id(+s: String, +want: Maybe<&2, String>) -> T:
  T{"id " ++ s, m.eq(U.url.id(s), want)}

def segs.eq(a: List<&2, String>, b: List<&2, String>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{x, xs} Con{y, ys}:
      String.eq(x, y) && segs.eq(xs, ys)
    case x y:
      False{}

def rows() -> List<&1, U.url.Row<String>>:
  [U.url.Row{[U.url.Lit{"a"}, U.url.Cap{}], +cs => U.url.id(String.concat(cs))},
   U.url.Row{[U.url.Lit{"a"}, U.url.Lit{"b"}], cs => Some{"never: the row above fits first"}},
   U.url.Row{[U.url.Cap{}, U.url.Cap{}], cs => Some{String.join(cs, "+")}}]

def route(+p: String, +want: Maybe<&2, String>) -> T:
  T{"route " ++ p, m.eq(U.url.route(String, rows(), U.url.segs(p)), want)}

def cases() -> List<&2, T>:
  [enc("", ""), enc("aZ09-._~", "aZ09-._~"), enc("a b", "a%20b"), enc("a/b", "a%2Fb"), enc("100%", "100%25"),
   enc("é", "%C3%A9"), enc("界", "%E7%95%8C"), enc("😀", "%F0%9F%98%80"), enc("+?#&=", "%2B%3F%23%26%3D"),
   comp("", ""), comp("aZ09-._~!'()*", "aZ09-._~!'()*"), comp("a b\nc", "a%20b%0Ac"),
   comp("Mensaje\nDe: José ¡hola!", "Mensaje%0ADe%3A%20Jos%C3%A9%20%C2%A1hola!"),
   comp("+?#&=/,;:@$", "%2B%3F%23%26%3D%2F%2C%3B%3A%40%24"), comp("😀", "%F0%9F%98%80"),
   mailto("contacto@adyza.com", "Contacto: José", "Hola\nmundo", "mailto:contacto@adyza.com?subject=Contacto%3A%20Jos%C3%A9&body=Hola%0D%0Amundo"),
   mailto("a@b", "", "x\r\ny", "mailto:a@b?body=x%0D%0Ay"), mailto("a@b", "s", "", "mailto:a@b?subject=s"),
   mailto("a@b", "", "", "mailto:a@b"), mailto("a b@c?d", "&=", "100%", "mailto:a%20b@c%3Fd?subject=%26%3D&body=100%25"),
   email("contacto@adyza.com", True{}), email("a@b", True{}), email("a.b+c@x-y.example.mx", True{}),
   email("!#$%&'*+/=?^_`{|}~-@a", True{}), email("a@" ++ String.repeat("b", 63n) ++ ".mx", True{}),
   email("", False{}), email("@adyza.com", False{}), email("a@", False{}), email("a@@b", False{}), email("a@b.", False{}),
   email("a@.b", False{}), email("a@-b", False{}), email("a@b-", False{}), email("a@b..c", False{}), email("a b@c", False{}),
   email("josé@x.mx", False{}), email("a@b_c", False{}), email("a@" ++ String.repeat("b", 64n) ++ ".mx", False{}),
   dec("a%20b", Some{"a b"}), dec("a+b", Some{"a+b"}), dec("%c3%a9", Some{"é"}), dec("%F0%9F%98%80", Some{"😀"}),
   dec("é", Some{"é"}), dec("%", None{}), dec("%2", None{}), dec("%GG", None{}), dec("%C3", None{}),
   dec("%C0%AF", None{}), dec("%ED%A0%80", None{}), dec("%F4%90%80%80", None{}), dec("%FF", None{}), dec("%80", None{}),
   id("42", Some{"42"}), id("007", Some{"7"}), id("0", Some{"0"}), id("000", Some{"0"}), id("", None{}), id("-1", None{}),
   id("1a", None{}), id(" 1", None{}),
   T{"segs", segs.eq(U.url.segs("//a//b c/"), ["a", "b c"])},
   T{"query", String.eq(U.url.q("?q=a+b%20c&q=2", "q"), "a b c")},
   T{"query none", String.eq(U.url.q("x=1", "q"), "")},
   T{"query flag", U.url.q.flag("dm=1&x", "dm=1") && Bool.not(U.url.q.flag("dm=10", "dm=1"))},
   route("/a/012", Some{"12"}), route("/a/b", None{}), route("/x/y", Some{"x+y"}), route("/x", None{}),
   disp("attachment; filename=\"report.html\"", Some{"report.html"}),
   disp("attachment; filename=\"Si2p____ngulo.html\"; filename*=UTF-8''Si2p%20%C3%A1ngulo.html", Some{"Si2p ángulo.html"}),
   disp("inline; filename*=utf-8''%E7%95%8C.txt", Some{"界.txt"}),
   disp("ATTACHMENT;FILENAME=a.txt", Some{"a.txt"}),
   disp("attachment; filename=\"x.html\"; filename*=UTF-8''%C3", Some{"x.html"}),
   disp("attachment; filename*=ISO-8859-1''a.txt; filename=b.txt", Some{"b.txt"}),
   disp("attachment", None{}), disp("attachment; filename=\"\"", None{}), disp("", None{}), disp("attachment; filename=\"  \"", None{})]

def count(ts: List<&2, T>, +ok: Nat, +all: Nat, +fails: String) -> String:
  match ts:
    case Nil{}:
      fails ++ "PASS: " ++ Nat.show(ok) ++ " / " ++ Nat.show(all)
    case Con{T{+n, +o}, t}:
      count(t, Bool.pick(Nat, o, Nat.add(ok, 1n), ok), Nat.add(all, 1n), Bool.pick(String, o, fails, fails ++ "FAIL: " ++ n ++ "\n"))

def report() -> String:
  count(cases(), 0n, 0n, "")

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(report())

# a long text (given by the caller: node passes 200,000 characters) encoded
# and decoded back, and split (no "/" in it: one segment), without a stack
# frame per character
def long.at(ok: Bool) -> String:
  match ok:
    case True{}:
      "long ok"
    case False{}:
      "long FAIL"

def long(+s: String) -> String:
  long.at(m.eq(U.url.dec(U.url.enc(s)), Some{s}) && Nat.is_eq(List.length(&2, String, U.url.segs(s)), 1n))
