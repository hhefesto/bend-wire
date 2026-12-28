import Base

# A URL's pieces as the page reads and writes them: a path segment
# %-encoded (RFC 3986's unreserved characters as they are, every other byte
# of the text's UTF-8 as %XX, upper-case: Xpsoasis.Route.encodeSegment) and
# decoded back strictly (a "%" not followed by two hex digits, or bytes that
# are not UTF-8, decode to nothing: decodeSegment); a path's segments; a
# query's fields.
#
# Every walk over a text is a tail call (a loop in JavaScript): an iPhone's
# JavaScript stack is small.

# Lists and strings
# -----------------

def url.rev(xs: List<&2, String>, acc: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      acc
    case Con{h, t}:
      url.rev(t, h <> acc)

def url.rev.u(xs: List<&2, U32>, acc: List<&2, U32>) -> List<&2, U32>:
  match xs:
    case Nil{}:
      acc
    case Con{h, t}:
      url.rev.u(t, h <> acc)

def url.rev.s(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      acc
    case SCon{c, t}:
      url.rev.s(t, SCon{c, acc})

# a piece ended: kept when it is not empty
def url.piece(cur: String, acc: List<&2, String>) -> List<&2, String>:
  match cur:
    case SNil{}:
      acc
    case SCon{c, t}:
      url.rev.s(SCon{c, t}, "") <> acc

# a split so far: the piece being read (reversed), the pieces read (the
# last first)
type url.Sp is Data:
  url.Sp{+cur: String, +acc: List<&2, String>}

def url.split.step(sep: Bool, +x: U32, st: url.Sp) -> url.Sp:
  match sep st:
    case True{} url.Sp{cur, acc}:
      url.Sp{"", url.piece(cur, acc)}
    case False{} url.Sp{cur, acc}:
      url.Sp{SCon{Chr{x}, cur}, acc}

def url.split.end(st: url.Sp) -> List<&2, String>:
  match st:
    case url.Sp{cur, acc}:
      url.rev(url.piece(cur, acc), [])

def url.split.go(s: String, +c: U32, st: url.Sp) -> List<&2, String>:
  match s:
    case SNil{}:
      url.split.end(st)
    case SCon{Chr{+x}, t}:
      url.split.go(t, c, url.split.step(U32.is_eq(x, c), x, st))

# the non-empty pieces of s between the separator c
def url.split(s: String, +c: U32) -> List<&2, String>:
  url.split.go(s, c, url.Sp{"", []})

# A path's segments: "/a//b/" is ["a", "b"] (Xpsoasis.Route's
# `filter (not . T.null) . T.splitOn "/"`)
def url.segs(s: String) -> List<&2, String>:
  url.split(s, 47)

# UTF-8
# -----

# a code point's UTF-8 bytes
def url.u8.at(one: Bool, two: Bool, three: Bool, +c: U32) -> List<&2, U32>:
  match one two three:
    case True{} _ _:
      [c]
    case False{} True{} _:
      [U32.or(192, U32.shrn(c, 6n)), U32.or(128, U32.and(c, 63))]
    case False{} False{} True{}:
      [U32.or(224, U32.shrn(c, 12n)), U32.or(128, U32.and(U32.shrn(c, 6n), 63)), U32.or(128, U32.and(c, 63))]
    case False{} False{} False{}:
      [U32.or(240, U32.shrn(c, 18n)), U32.or(128, U32.and(U32.shrn(c, 12n), 63)), U32.or(128, U32.and(U32.shrn(c, 6n), 63)), U32.or(128, U32.and(c, 63))]

def url.u8(+c: U32) -> List<&2, U32>:
  url.u8.at(U32.is_lt(c, 128), U32.is_lt(c, 2048), U32.is_lt(c, 65536), c)

# A UTF-8 read so far: the continuation bytes still needed, the code point so
# far, how many bytes its sequence has, whether all was well, and the
# characters read (reversed)
type url.D is Data:
  url.D{+need: U32, +cp: U32, +len: U32, +ok: Bool, +acc: String}

def url.d.bad(acc: String) -> url.D:
  url.D{0, 0, 0, False{}, acc}

# a whole sequence's code point: not longer than it needs, not a surrogate,
# not past U+10FFFF
def url.d.fits.at(two: Bool, three: Bool, +cp: U32) -> Bool:
  match two three:
    case True{} _:
      U32.is_ge(cp, 128)
    case False{} True{}:
      U32.is_ge(cp, 2048) && Bool.not(U32.is_ge(cp, 55296) && U32.is_lt(cp, 57344))
    case False{} False{}:
      U32.is_ge(cp, 65536) && U32.is_lt(cp, 1114112)

def url.d.fits(+cp: U32, +len: U32) -> Bool:
  url.d.fits.at(U32.is_eq(len, 2), U32.is_eq(len, 3), cp)

def url.d.done.ok(fits: Bool, +cp: U32, acc: String) -> url.D:
  match fits:
    case True{}:
      url.D{0, 0, 0, True{}, SCon{Chr{cp}, acc}}
    case False{}:
      url.d.bad(acc)

def url.d.cont.at(last: Bool, +need: U32, +cp: U32, +len: U32, acc: String) -> url.D:
  match last:
    case True{}:
      url.d.done.ok(url.d.fits(cp, len), cp, acc)
    case False{}:
      url.D{(need - 1 : U32), cp, len, True{}, acc}

# a continuation byte
def url.d.cont(isc: Bool, +need: U32, +cp: U32, +len: U32, +b: U32, acc: String) -> url.D:
  match isc:
    case False{}:
      url.d.bad(acc)
    case True{}:
      url.d.cont.at(U32.is_eq(need, 1), need, U32.or(U32.shln(cp, 6n), U32.and(b, 63)), len, acc)

# a byte that begins a character
def url.d.lead(ascii: Bool, two: Bool, three: Bool, four: Bool, +b: U32, acc: String) -> url.D:
  match ascii two three four:
    case True{} _ _ _:
      url.D{0, 0, 0, True{}, SCon{Chr{b}, acc}}
    case False{} True{} _ _:
      url.D{1, U32.and(b, 31), 2, True{}, acc}
    case False{} False{} True{} _:
      url.D{2, U32.and(b, 15), 3, True{}, acc}
    case False{} False{} False{} True{}:
      url.D{3, U32.and(b, 7), 4, True{}, acc}
    case False{} False{} False{} False{}:
      url.d.bad(acc)

def url.d.step.at(bad: Bool, fresh: Bool, +need: U32, +cp: U32, +len: U32, +b: U32, acc: String) -> url.D:
  match bad fresh:
    case True{} _:
      url.d.bad(acc)
    case False{} True{}:
      url.d.lead(U32.is_lt(b, 128), U32.is_ge(b, 194) && U32.is_lt(b, 224),
                 U32.is_ge(b, 224) && U32.is_lt(b, 240), U32.is_ge(b, 240) && U32.is_lt(b, 245), b, acc)
    case False{} False{}:
      url.d.cont(U32.is_ge(b, 128) && U32.is_lt(b, 192), need, cp, len, b, acc)

def url.d.step(d: url.D, +b: U32) -> url.D:
  match d:
    case url.D{+need, +cp, +len, +ok, acc}:
      url.d.step.at(Bool.not(ok), U32.is_eq(need, 0), need, cp, len, b, acc)

def url.d.go(bs: List<&2, U32>, d: url.D) -> url.D:
  match bs:
    case Nil{}:
      d
    case Con{+b, t}:
      url.d.go(t, url.d.step(d, b))

def url.d.end.at(ok: Bool, acc: String) -> Maybe<&2, String>:
  match ok:
    case True{}:
      Some{url.rev.s(acc, "")}
    case False{}:
      None{}

def url.d.end(d: url.D) -> Maybe<&2, String>:
  match d:
    case url.D{+need, cp, len, +ok, acc}:
      url.d.end.at(ok && U32.is_eq(need, 0), acc)

# bytes read as UTF-8, strictly
def url.utf8(bs: List<&2, U32>) -> Maybe<&2, String>:
  url.d.end(url.d.go(bs, url.D{0, 0, 0, True{}, ""}))

# Hex
# ---

def url.hexv.at(dig: Bool, up: Bool, low: Bool, +c: U32) -> Maybe<&2, U32>:
  match dig up low:
    case True{} _ _:
      Some{(c - 48 : U32)}
    case False{} True{} _:
      Some{(c - 55 : U32)}
    case False{} False{} True{}:
      Some{(c - 87 : U32)}
    case False{} False{} False{}:
      None{}

def url.hexv(+c: U32) -> Maybe<&2, U32>:
  url.hexv.at(U32.is_ge(c, 48) && U32.is_le(c, 57), U32.is_ge(c, 65) && U32.is_le(c, 70),
              U32.is_ge(c, 97) && U32.is_le(c, 102), c)

def url.hexd.at(dig: Bool, +n: U32) -> Char:
  match dig:
    case True{}:
      Chr{(n + 48 : U32)}
    case False{}:
      Chr{(n + 55 : U32)}

# a nibble's upper-case hex digit
def url.hexd(+n: U32) -> Char:
  url.hexd.at(U32.is_lt(n, 10), n)

# Encoding
# --------

# RFC 3986's unreserved: A-Z a-z 0-9 - . _ ~
def url.unreserved(+b: U32) -> Bool:
  (U32.is_ge(b, 65) && U32.is_le(b, 90)) || (U32.is_ge(b, 97) && U32.is_le(b, 122))
    || (U32.is_ge(b, 48) && U32.is_le(b, 57))
    || U32.is_eq(b, 45) || U32.is_eq(b, 46) || U32.is_eq(b, 95) || U32.is_eq(b, 126)

# a byte's text, reversed onto acc
def url.enc.byte(plain: Bool, +b: U32, acc: String) -> String:
  match plain:
    case True{}:
      SCon{Chr{b}, acc}
    case False{}:
      SCon{url.hexd(U32.and(b, 15)), SCon{url.hexd(U32.shrn(b, 4n)), SCon{'%', acc}}}

def url.enc.bytes(bs: List<&2, U32>, acc: String) -> String:
  match bs:
    case Nil{}:
      acc
    case Con{+b, t}:
      url.enc.bytes(t, url.enc.byte(url.unreserved(b), b, acc))

def url.enc.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      url.rev.s(acc, "")
    case SCon{Chr{+c}, t}:
      url.enc.go(t, url.enc.bytes(url.u8(c), acc))

# a text as one path segment (Xpsoasis.Route.encodeSegment)
def url.enc(s: String) -> String:
  url.enc.go(s, "")

# JavaScript's encodeURIComponent keeps ! ' ( ) * as well as the unreserved
def url.comp.plain(+b: U32) -> Bool:
  url.unreserved(b) || U32.is_eq(b, 33) || U32.is_eq(b, 39) || U32.is_eq(b, 40)
    || U32.is_eq(b, 41) || U32.is_eq(b, 42)

def url.comp.bytes(bs: List<&2, U32>, acc: String) -> String:
  match bs:
    case Nil{}:
      acc
    case Con{+b, t}:
      url.comp.bytes(t, url.enc.byte(url.comp.plain(b), b, acc))

def url.comp.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      url.rev.s(acc, "")
    case SCon{Chr{+c}, t}:
      url.comp.go(t, url.comp.bytes(url.u8(c), acc))

# a text as JavaScript's encodeURIComponent writes it (a query's value, a
# wa.me link's text): every byte of its UTF-8 as %XX but A-Z a-z 0-9 and
# - _ . ! ~ * ' ( ), byte for byte the browser's
def url.enc.component(s: String) -> String:
  url.comp.go(s, "")

# Decoding
# --------

# A %-read so far: 0 in plain text, 1 after a "%", 2 after "%" and a digit
# (hi); whether all was well; the bytes (reversed)
type url.P is Data:
  url.P{+st: U32, +hi: U32, +ok: Bool, +out: List<&2, U32>}

def url.p.onto(bs: List<&2, U32>, out: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      out
    case Con{h, t}:
      url.p.onto(t, h <> out)

def url.p.plain(pct: Bool, +c: U32, +ok: Bool, out: List<&2, U32>) -> url.P:
  match pct:
    case True{}:
      url.P{1, 0, ok, out}
    case False{}:
      url.P{0, 0, ok, url.p.onto(url.u8(c), out)}

def url.p.pair(a: Maybe<&2, U32>, b: Maybe<&2, U32>, +ok: Bool, out: List<&2, U32>) -> url.P:
  match a b:
    case Some{+x} Some{+y}:
      url.P{0, 0, ok, (x * 16 + y : U32) <> out}
    case _ _:
      url.P{0, 0, False{}, out}

def url.p.at(zero: Bool, one: Bool, +hi: U32, +ok: Bool, out: List<&2, U32>, +c: U32) -> url.P:
  match zero one:
    case True{} _:
      url.p.plain(U32.is_eq(c, 37), c, ok, out)
    case False{} True{}:
      url.P{2, c, ok, out}
    case False{} False{}:
      url.p.pair(url.hexv(hi), url.hexv(c), ok, out)

def url.p.step(p: url.P, +c: U32) -> url.P:
  match p:
    case url.P{+st, +hi, +ok, out}:
      url.p.at(U32.is_eq(st, 0), U32.is_eq(st, 1), hi, ok, out, c)

def url.p.go(s: String, p: url.P) -> url.P:
  match s:
    case SNil{}:
      p
    case SCon{Chr{+c}, t}:
      url.p.go(t, url.p.step(p, c))

def url.p.end.at(ok: Bool, out: List<&2, U32>) -> Maybe<&2, String>:
  match ok:
    case True{}:
      url.utf8(url.rev.u(out, []))
    case False{}:
      None{}

def url.p.end(p: url.P) -> Maybe<&2, String>:
  match p:
    case url.P{+st, hi, +ok, out}:
      url.p.end.at(ok && U32.is_eq(st, 0), out)

# a path segment decoded (Xpsoasis.Route.decodeSegment): nothing when a "%"
# is not two hex digits or the bytes are not UTF-8
def url.dec(s: String) -> Maybe<&2, String>:
  url.p.end(url.p.go(s, url.P{0, 0, True{}, []}))

# Queries
# -------

# "+" as a space (a form's query)
def url.plus.c(+c: U32) -> Char:
  Chr{Bool.pick(U32, U32.is_eq(c, 43), 32, c)}

def url.plus.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      url.rev.s(acc, "")
    case SCon{Chr{+c}, t}:
      url.plus.go(t, SCon{url.plus.c(c), acc})

def url.plus(s: String) -> String:
  url.plus.go(s, "")

def url.q.dec.or(m: Maybe<&2, String>, raw: String) -> String:
  match m:
    case Some{s}:
      s
    case None{}:
      raw

# A query component's text: "+" a space, then as a segment; what does not
# decode is kept as written
def url.q.dec(+s: String) -> String:
  url.q.dec.or(url.dec(url.plus(s)), s)

def url.q.trim(+q: String) -> String:
  Bool.pick(String, String.starts_with(q, "?"), String.drop(q, 1n), q)

def url.q.look.if(hit: Bool, +f: String, +k: String, more: Unit -> Maybe<&2, String>) -> Maybe<&2, String>:
  match hit:
    case True{}:
      Some{url.q.dec(String.drop(f, Nat.add(String.length(k), 1n)))}
    case False{}:
      more(Unit{})

# the first field's value for a key
def url.q.look(fs: List<&2, String>, +k: String) -> Maybe<&2, String>:
  match fs:
    case Nil{}:
      None{}
    case Con{+f, t}:
      url.q.look.if(String.starts_with(f, k ++ "="), f, k, u => url.q.look(t, k))

# The query's value for a key: q is the text after "?" (with or without it)
def url.q.get(+q: String, +k: String) -> Maybe<&2, String>:
  url.q.look(url.split(url.q.trim(q), 38), k)

def url.q.or(m: Maybe<&2, String>) -> String:
  match m:
    case Some{s}:
      s
    case None{}:
      ""

def url.q(+q: String, +k: String) -> String:
  url.q.or(url.q.get(q, k))

# whether the query has this field exactly ("dm=1")
def url.q.has(fs: List<&2, String>, +f: String) -> Bool:
  match fs:
    case Nil{}:
      False{}
    case Con{+x, t}:
      String.eq(x, f) || url.q.has(t, f)

def url.q.flag(+q: String, +f: String) -> Bool:
  url.q.has(url.split(url.q.trim(q), 38), f)

# A query component written: as a segment (a space as "%20")
def url.q.enc(s: String) -> String:
  url.enc(s)

# Numbers in a path
# -----------------

# An id as a path carries it: decimal digits (one at least), as their
# canonical text (leading zeros dropped: "007" is "7"); anything else is
# nothing. (Haskell's `readMaybe` for an Int64 also takes a sign, spaces,
# parentheses, 0x/0o literals, and wraps past 2^63; a page's ids are none of
# those.)
type url.N is Data:
  url.N{+ok: Bool, +any: Bool, +acc: String}

def url.id.step(dig: Bool, zero: Bool, +x: U32, st: url.N) -> url.N:
  match dig zero st:
    case False{} _ url.N{ok, any, acc}:
      url.N{False{}, any, acc}
    case True{} True{} url.N{ok, any, SNil{}}:
      url.N{ok, True{}, SNil{}}
    case True{} z url.N{ok, any, acc}:
      url.N{ok, True{}, SCon{Chr{x}, acc}}

def url.id.go(s: String, st: url.N) -> url.N:
  match s:
    case SNil{}:
      st
    case SCon{Chr{+x}, t}:
      url.id.go(t, url.id.step(U32.is_ge(x, 48) && U32.is_le(x, 57), U32.is_eq(x, 48), x, st))

def url.id.end(st: url.N) -> Maybe<&2, String>:
  match st:
    case url.N{True{}, True{}, SNil{}}:
      Some{"0"}
    case url.N{True{}, True{}, SCon{c, t}}:
      Some{url.rev.s(SCon{c, t}, "")}
    case x:
      None{}

def url.id(s: String) -> Maybe<&2, String>:
  url.id.end(url.id.go(s, url.N{True{}, False{}, ""}))

# Routing a path
# --------------

# A path's pattern, a segment at a time: this text, or any segment (a
# capture).
type url.Seg is Data:
  url.Lit{+s: String}
  url.Cap{}

def url.pat.lit(same: Bool, more: Unit -> Maybe<&2, List<&2, String>>) -> Maybe<&2, List<&2, String>>:
  match same:
    case True{}:
      more(Unit{})
    case False{}:
      None{}

# whether segments ss fit pattern ps (as many, each literal the same): the
# captures, in order
def url.pat(ps: List<&2, url.Seg>, ss: List<&2, String>, caps: List<&2, String>) -> Maybe<&2, List<&2, String>>:
  match ps ss:
    case Nil{} Nil{}:
      Some{url.rev(caps, [])}
    case Con{url.Lit{+l}, pt} Con{+s, st}:
      url.pat.lit(String.eq(l, s), u => url.pat(pt, st, caps))
    case Con{url.Cap{}, pt} Con{s, st}:
      url.pat(pt, st, s <> caps)
    case x y:
      None{}

# A route table's row: a pattern, and what its captures make (nothing: the
# path is the row's, and still no route, as a capture that does not read).
type url.Row<-A: Data> is Type:
  url.Row{pat: List<&2, url.Seg>, mk: List<&2, String> -> Maybe<&2, A>}

def url.row.at(-A: Data, m: Maybe<&2, List<&2, String>>, mk: List<&2, String> -> Maybe<&2, A>, more: Unit -> Maybe<&2, A>) -> Maybe<&2, A>:
  match m:
    case Some{caps}:
      mk(caps)
    case None{}:
      more(Unit{})

# A path's route: the first row whose pattern the segments fit decides
# (a later row is not tried even when the first makes nothing), as a
# Haskell `case` over the segments does.
def url.route(-A: Data, rows: List<&1, url.Row<A>>, +ss: List<&2, String>) -> Maybe<&2, A>:
  match rows:
    case Nil{}:
      None{}
    case Con{url.Row{p, mk}, t}:
      url.row.at(A, url.pat(p, ss, []), mk, u => url.route(A, t, ss))

# mailto: links (RFC 6068) and e-mail addresses
# ----------------------------------------------

# an address's bytes as encodeURIComponent writes them, but its @ kept
def url.addr.bytes(bs: List<&2, U32>, acc: String) -> String:
  match bs:
    case Nil{}:
      acc
    case Con{+b, t}:
      url.addr.bytes(t, url.enc.byte(url.comp.plain(b) || U32.is_eq(b, 64), b, acc))

def url.addr.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      url.rev.s(acc, "")
    case SCon{Chr{+c}, t}:
      url.addr.go(t, url.addr.bytes(url.u8(c), acc))

# a character onto acc (reversed), a body's line breaks as RFC 6068 asks
# them: a CR left out, an LF written CR LF
def url.crlf.at(cr: Bool, lf: Bool, +c: U32, acc: String) -> String:
  match cr lf:
    case True{} _:
      acc
    case False{} True{}:
      SCon{Chr{10}, SCon{Chr{13}, acc}}
    case False{} False{}:
      SCon{Chr{c}, acc}

def url.crlf.go(s: String, acc: String) -> String:
  match s:
    case SNil{}:
      url.rev.s(acc, "")
    case SCon{Chr{+c}, t}:
      url.crlf.go(t, url.crlf.at(U32.is_eq(c, 13), U32.is_eq(c, 10), c, acc))

def url.mailto.field(+name: String, +v: String, empty: Bool) -> String:
  match empty:
    case True{}:
      ""
    case False{}:
      name ++ "=" ++ url.enc.component(v)

def url.mailto.q.at(ae: Bool, be: Bool, +a: String, +b: String) -> String:
  match ae be:
    case True{} True{}:
      ""
    case True{} False{}:
      "?" ++ b
    case False{} True{}:
      "?" ++ a
    case False{} False{}:
      "?" ++ a ++ "&" ++ b

def url.mailto.q(+a: String, +b: String) -> String:
  url.mailto.q.at(String.eq(a, ""), String.eq(b, ""), a, b)

# A mailto: link (RFC 6068) to an address, with a subject and a body: the
# address as written but for bytes a URL cannot carry (its @ kept), the
# subject and the body as encodeURIComponent writes them, the body's line
# breaks as %0D%0A; an empty subject or body left out. Followed, it opens
# the reader's mail app at a message to the address, those filled in: a
# contact form a page without a server of its own sends.
def url.mailto(+to: String, +subject: String, +body: String) -> String:
  "mailto:" ++ url.addr.go(to, "")
    ++ url.mailto.q(url.mailto.field("subject", subject, String.eq(subject, "")),
                    url.mailto.field("body", url.crlf.go(body, ""), String.eq(body, "")))

# A-Z a-z 0-9
def url.alnum(+b: U32) -> Bool:
  (U32.is_ge(b, 65) && U32.is_le(b, 90)) || (U32.is_ge(b, 97) && U32.is_le(b, 122))
    || (U32.is_ge(b, 48) && U32.is_le(b, 57))

# a character an address's local part may have: A-Z a-z 0-9 and
# . ! # $ % & ' * + / = ? ^ _ ` { | } ~ -
def url.email.atext(+b: U32) -> Bool:
  url.alnum(b) || U32.is_eq(b, 46) || U32.is_eq(b, 33) || (U32.is_ge(b, 35) && U32.is_le(b, 39))
    || U32.is_eq(b, 42) || U32.is_eq(b, 43) || U32.is_eq(b, 47) || U32.is_eq(b, 61)
    || U32.is_eq(b, 63) || (U32.is_ge(b, 94) && U32.is_le(b, 96))
    || (U32.is_ge(b, 123) && U32.is_le(b, 126)) || U32.is_eq(b, 45)

# an address read so far: in its local part (whether a character was
# read); in a label of its domain (its length, whether its last character
# was -); not an address
type url.Em is Data:
  url.EmLocal{+any: Bool}
  url.EmLabel{+len: U32, +dash: Bool}
  url.EmBad{}

def url.em.local(at: Bool, ok: Bool, any: Bool) -> url.Em:
  match at ok:
    case True{} _:
      Bool.pick(url.Em, any, url.EmLabel{0, False{}}, url.EmBad{})
    case False{} True{}:
      url.EmLocal{True{}}
    case False{} False{}:
      url.EmBad{}

# a label: 1 to 63 characters, A-Z a-z 0-9 and -, not beginning or ending with -
def url.em.label(dot: Bool, an: Bool, dash: Bool, +len: U32, last: Bool) -> url.Em:
  match dot an dash:
    case True{} _ _:
      Bool.pick(url.Em, U32.is_gt(len, 0) && Bool.not(last), url.EmLabel{0, False{}}, url.EmBad{})
    case False{} True{} _:
      Bool.pick(url.Em, U32.is_lt(len, 63), url.EmLabel{(len + 1 : U32), False{}}, url.EmBad{})
    case False{} False{} True{}:
      Bool.pick(url.Em, U32.is_gt(len, 0) && U32.is_lt(len, 63), url.EmLabel{(len + 1 : U32), True{}}, url.EmBad{})
    case False{} False{} False{}:
      url.EmBad{}

def url.em.step(st: url.Em, +c: U32) -> url.Em:
  match st:
    case url.EmLocal{any}:
      url.em.local(U32.is_eq(c, 64), url.email.atext(c), any)
    case url.EmLabel{+len, last}:
      url.em.label(U32.is_eq(c, 46), url.alnum(c), U32.is_eq(c, 45), len, last)
    case url.EmBad{}:
      url.EmBad{}

def url.em.go(s: String, st: url.Em) -> url.Em:
  match s:
    case SNil{}:
      st
    case SCon{Chr{+c}, t}:
      url.em.go(t, url.em.step(st, c))

def url.em.end(st: url.Em) -> Bool:
  match st:
    case url.EmLocal{any}:
      False{}
    case url.EmLabel{+len, last}:
      U32.is_gt(len, 0) && Bool.not(last)
    case url.EmBad{}:
      False{}

# Whether s is a valid e-mail address as HTML's <input type=email> takes
# one (WHATWG's rule, which jQuery Validation's `email` checks too): a
# local part of A-Z a-z 0-9 and .!#$%&'*+/=?^_`{|}~-, an @, then labels
# of 1 to 63 A-Z a-z 0-9 and - (not first or last) between dots. No
# top-level domain is asked for ("a@b" is one), nothing outside ASCII is
# taken.
def url.email.valid(s: String) -> Bool:
  url.em.end(url.em.go(s, url.EmLocal{False{}}))

# Content-Disposition
# -------------------

# a parameter's value: the first of the pieces, stripped, that begins with
# key in any case (key written lower-case)
def url.param.if(hit: Bool, +q: String, +key: String, more: Unit -> Maybe<&2, String>) -> Maybe<&2, String>:
  match hit:
    case True{}:
      Some{String.drop(q, String.length(key))}
    case False{}:
      more(Unit{})

def url.param(ps: List<&2, String>, +key: String) -> Maybe<&2, String>:
  match ps:
    case Nil{}:
      None{}
    case Con{+p, t}:
      +q = String.trim(p)
      url.param.if(String.starts_with(String.to_lower(q), key), q, key, u => url.param(t, key))

# a value without the quotes around it (Data.Text's dropAround (== '"'))
def url.unq.front(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{Chr{+c}, +t}:
      Bool.pick(String, U32.is_eq(c, 34), url.unq.front(t), SCon{Chr{c}, t})

def url.unquote(+s: String) -> String:
  String.reverse(url.unq.front(String.reverse(url.unq.front(s))))

# the encoded half, filename*=UTF-8''..., %-decoded as UTF-8 (strictly:
# one that is not well-formed gives nothing, and the plain half is taken)
def url.disp.enc.at(ok: Bool, +v: String) -> Maybe<&2, String>:
  match ok:
    case True{}:
      url.dec(String.drop(v, 7n))
    case False{}:
      None{}

def url.disp.enc(m: Maybe<&2, String>) -> Maybe<&2, String>:
  match m:
    case Some{+v}:
      url.disp.enc.at(String.starts_with(String.to_lower(v), "utf-8''"), v)
    case None{}:
      None{}

def url.disp.plain(m: Maybe<&2, String>) -> Maybe<&2, String>:
  match m:
    case Some{+v}:
      Some{url.unquote(v)}
    case None{}:
      None{}

# a name, unless it is empty or only spaces
def url.disp.some(m: Maybe<&2, String>) -> Maybe<&2, String>:
  match m:
    case Some{+v}:
      Bool.pick(Maybe<&2, String>, String.is_empty(String.trim(v)), None{}, Some{v})
    case None{}:
      None{}

def url.disp.pick(e: Maybe<&2, String>, p: Maybe<&2, String>) -> Maybe<&2, String>:
  match e:
    case Some{+v}:
      Some{v}
    case None{}:
      p

# The file name a Content-Disposition header gives (RFC 6266, the two
# halves AASpectra's routes_v2.cpp attachmentDisposition writes):
# filename*=UTF-8''... decoded when it is there, else filename=..., its
# quotes taken off; nothing when neither is there or the name is empty
# (aanalyzer-frontend-reflex's dispositionFileName, Api.hs, 698c6df1, but
# for a filename* that is not well-formed UTF-8: that one decodes
# leniently there, and gives way to filename here).
def url.disposition(+h: String) -> Maybe<&2, String>:
  +ps = url.split(h, 59)
  url.disp.some(url.disp.pick(url.disp.enc(url.param(ps, "filename*=")), url.disp.plain(url.param(ps, "filename="))))
