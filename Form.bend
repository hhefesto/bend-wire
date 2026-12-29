import Base
import ./Wire.bend as W

# Form: a request's form, read as wai-extra's parseRequestBodyEx reads it
# (Network.Wai.Parse, wai-extra 3.1.18; servant-multipart hands it its body):
# a body of "application/x-www-form-urlencoded" is a query's fields; one of
# "multipart/form-data" is parts between its boundary's lines, each a field
# or a file; any other is no form.
#
# What it means. A multipart body is read as wai-extra reads it: a line is
# skipped (the boundary's), then header lines up to an empty one (none:
# the form ends); a part's Content-Disposition names it (no name: the part
# is passed over), its `filename` makes it a file (Content-Type its type,
# "application/octet-stream" when none); its bytes run up to the next
# "--BOUNDARY" anywhere after them, less one line end before it; no
# boundary after them: they run to the end, and the form ends there.
# wai-extra's limits are thrown as it throws them, and answered as warp
# answers what is thrown: a line over its length is 431, a part's bytes
# over its limit 413 (PayloadTooLarge), a name over its length, a file past
# the number of files, a header past the number of lines or fields over
# their total 500.
#
# The body is a file (bend-wire's spool, Serve.bend): read where it is
# needed, never whole. A file's bytes stay there: the form says where they
# are (`off`, `size`). Where the boundaries are is found first, the body's
# pieces searched in parallel (`fm.scan`).
#
# One measure is warp's own and is not known here: how the body came in
# pieces. wai-extra counts a part's bytes as it reads pieces, so the bytes
# that follow the part in the piece where its boundary ends count too; here
# they are what follows it up to 16384 bytes (warp's buffer), or the end.
#
# Every def is prefixed `fm.` (a program's defs share one namespace).

# a field: its name and value, as bytes
type fm.Field is Data:
  fm.Field{name: List<&2, U32>, value: List<&2, U32>}

# a file: its field's name, the name and type the client gave it, and
# where its bytes are in the body
type fm.File is Data:
  fm.File{name: List<&2, U32>, filename: List<&2, U32>, ctype: List<&2, U32>, off: U32, size: U32}

# a form: its fields and files in the body's order, and what was thrown (0
# nothing; else the status warp answers it with: 413, 431, 500)
type fm.Form is Data:
  fm.Form{fields: List<&2, fm.Field>, files: List<&2, fm.File>, thrown: U32}

# ParseRequestBodyOptions (None: no limit): a name's length, the number of
# files, a file's size, the fields' total size, a part's header lines, a
# line's length (wai-extra has the files' total size too: not here)
type fm.Opts is Data:
  fm.Opts{key: Maybe<&2, U32>, files: Maybe<&2, U32>, file: Maybe<&2, U32>, parms: Maybe<&2, U32>, lines: Maybe<&2, U32>, line: Maybe<&2, U32>}

# defaultParseRequestBodyOptions, with a file's size
def fm.opts(file: Maybe<&2, U32>) -> fm.Opts:
  fm.Opts{Some{32}, Some{10}, file, Some{65336}, Some{32}, Some{8190}}

# what a body is, by its Content-Type
type fm.Kind is Data:
  fm.Not{}
  fm.Url{}
  fm.Multi{boundary: List<&2, U32>}

# Bytes
# -----

def fm.bytes(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      []
    case SCon{Chr{+c}, t}:
      c <> fm.bytes(t)

def fm.len(bs: List<&2, U32>, +n: U32) -> U32:
  match bs:
    case Nil{}:
      n
    case Con{b, t}:
      fm.len(t, (n + 1 : U32))

def fm.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{+x, s} Con{+y, t}:
      U32.is_eq(x, y) && fm.eq(s, t)
    case p q:
      False{}

# two byte lists (a pair of them, as Data)
type fm.Two is Data:
  fm.Two{a: List<&2, U32>, b: List<&2, U32>}

def fm.two.cons(+b: U32, p: fm.Two) -> fm.Two:
  match p:
    case fm.Two{x, y}:
      fm.Two{b <> x, y}

def fm.brk.at(hit: Bool, +b: U32, +t: List<&2, U32>, more: Unit -> fm.Two) -> fm.Two:
  match hit:
    case True{}:
      fm.Two{[], b <> t}
    case False{}:
      fm.two.cons(b, more(Unit{}))

# S.break: up to the first byte that is c or d, and from it
def fm.brk(bs: List<&2, U32>, +c: U32, +d: U32) -> fm.Two:
  match bs:
    case Nil{}:
      fm.Two{[], []}
    case Con{+b, +t}:
      fm.brk.at(U32.is_eq(b, c) || U32.is_eq(b, d), b, t, u => fm.brk(t, c, d))

def fm.tail(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{b, t}:
      t

def fm.drop.sp.at(sp: Bool, +b: U32, +t: List<&2, U32>, more: Unit -> List<&2, U32>) -> List<&2, U32>:
  match sp:
    case True{}:
      more(Unit{})
    case False{}:
      b <> t

# leading spaces (" " only) off
def fm.drop.sp(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{+b, +t}:
      fm.drop.sp.at(U32.is_eq(b, 32), b, t, u => fm.drop.sp(t))

def fm.rev(bs: List<&2, U32>) -> List<&2, U32>:
  List.reverse(&2, U32, bs)

# spaces off both ends
def fm.strip(bs: List<&2, U32>) -> List<&2, U32>:
  fm.rev(fm.drop.sp(fm.rev(fm.drop.sp(bs))))

def fm.last.is(bs: List<&2, U32>, +c: U32) -> Bool:
  match bs:
    case Nil{}:
      False{}
    case Con{+b, t}:
      U32.is_eq(b, c)

# the last byte off when it is c (bs reversed)
def fm.drop.last(rev: List<&2, U32>, +c: U32) -> List<&2, U32>:
  match rev:
    case Nil{}:
      []
    case Con{+b, +t}:
      Bool.pick(List<&2, U32>, U32.is_eq(b, c), t, b <> t)

# killCR: a last "\r" off
def fm.kill.cr(bs: List<&2, U32>) -> List<&2, U32>:
  fm.rev(fm.drop.last(fm.rev(bs), 13))

# CI's foldCase of a byte: ASCII's and Latin-1's capitals made small
def fm.fold(+b: U32) -> U32:
  Bool.pick(U32, (U32.is_ge(b, 65) && U32.is_le(b, 90)) || (U32.is_ge(b, 192) && U32.is_le(b, 222) && U32.is_ne(b, 215)), (b + 32 : U32), b)

def fm.ci.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{+x, s} Con{+y, t}:
      U32.is_eq(fm.fold(x), fm.fold(y)) && fm.ci.eq(s, t)
    case p q:
      False{}

# What a body is
# --------------

# parseContentType's attributes: "k=v" pieces between ";"s, each stripped
# of spaces, a value of more than two bytes in double quotes taken out of
# them
def fm.dq(+v: List<&2, U32>) -> List<&2, U32>:
  Bool.pick(List<&2, U32>, U32.is_gt(fm.len(v, 0), 2) && fm.last.is(v, 34) && fm.last.is(fm.rev(v), 34), fm.rev(fm.tail(fm.rev(fm.tail(v)))), v)

def fm.attr(p: fm.Two) -> fm.Two:
  match p:
    case fm.Two{k, v}:
      fm.Two{fm.strip(k), fm.dq(fm.strip(fm.tail(v)))}

def fm.attrs.at(p: fm.Two, more: List<&2, U32> -> List<&2, fm.Two>) -> List<&2, fm.Two>:
  match p:
    case fm.Two{x, rest}:
      fm.attr(fm.brk(x, 61, 61)) <> more(fm.tail(rest))

def fm.attrs(fuel: Nat, bs: List<&2, U32>) -> List<&2, fm.Two>:
  match fuel bs:
    case 0n x:
      []
    case 1n+p Nil{}:
      []
    case 1n+p Con{+b, +t}:
      fm.attrs.at(fm.brk(b <> t, 59, 59), r => fm.attrs(p, r))

def fm.lookup(xs: List<&2, fm.Two>, +k: List<&2, U32>) -> Maybe<&2, List<&2, U32>>:
  match xs:
    case Nil{}:
      None{}
    case Con{fm.Two{+a, +v}, t}:
      W.wr.if(Maybe<&2, List<&2, U32>>, fm.eq(a, k), u => Some{v}, u => fm.lookup(t, k))

def fm.ctype.of(p: fm.Two) -> List<&2, U32> & List<&2, fm.Two>:
  match p:
    case fm.Two{c, +rest}:
      (c, fm.attrs(U32.to_nat(fm.len(rest, 1)), fm.tail(rest)))

# parseContentType: the type and its attributes
def fm.ctype(bs: List<&2, U32>) -> List<&2, U32> & List<&2, fm.Two>:
  fm.ctype.of(fm.brk(bs, 59, 59))

def fm.kind.url(+c: List<&2, U32>) -> fm.Kind:
  Bool.pick(fm.Kind, fm.eq(c, fm.bytes("application/x-www-form-urlencoded")), fm.Url{}, fm.Not{})

def fm.kind.of(+c: List<&2, U32>, b: Maybe<&2, List<&2, U32>>) -> fm.Kind:
  match b:
    case Some{bd}:
      W.wr.if(fm.Kind, fm.eq(c, fm.bytes("multipart/form-data")), u => fm.Multi{bd}, u => fm.kind.url(c))
    case None{}:
      fm.kind.url(c)

def fm.kind.ct(p: List<&2, U32> & List<&2, fm.Two>) -> fm.Kind:
  match p:
    case (+c, attrs):
      fm.kind.of(c, fm.lookup(attrs, fm.bytes("boundary")))

# getRequestBodyType, of a Content-Type's bytes (a request with none is
# fm.Not{}); servant-multipart takes the body as a form only for the two
# kinds (fuzzyMultipartCTCheck)
def fm.kind(ct: List<&2, U32>) -> fm.Kind:
  fm.kind.ct(fm.ctype(ct))

# A field's name and value in a query (http-types' parseSimpleQuery)
# ------------------------------------------------------------------

def fm.hex(+c: U32) -> U32:
  Bool.pick(U32, U32.is_ge(c, 48) && U32.is_le(c, 57), (c - 48 : U32), Bool.pick(U32, U32.is_ge(c, 97) && U32.is_le(c, 102), (c - 87 : U32), Bool.pick(U32, U32.is_ge(c, 65) && U32.is_le(c, 70), (c - 55 : U32), 16)))

def fm.pct.two(t: List<&2, U32>) -> fm.Two:
  match t:
    case Con{+x, Con{+y, +r}}:
      Bool.pick(fm.Two, U32.is_lt(fm.hex(x), 16) && U32.is_lt(fm.hex(y), 16), fm.Two{[(fm.hex(x) * 16 + fm.hex(y) : U32)], r}, fm.Two{[37], x <> y <> r})
    case r:
      fm.Two{[37], r}

def fm.emit(p: fm.Two, more: List<&2, U32> -> List<&2, U32>) -> List<&2, U32>:
  match p:
    case fm.Two{pre, rest}:
      List.append(&2, U32, pre, more(rest))

def fm.pct.at(pct: Bool, +b: U32, +t: List<&2, U32>, more: List<&2, U32> -> List<&2, U32>) -> List<&2, U32>:
  match pct:
    case True{}:
      fm.emit(fm.pct.two(t), more)
    case False{}:
      Bool.pick(U32, U32.is_eq(b, 43), 32, b) <> more(t)

# urlDecode True: "+" a space, "%XX" its byte, any other "%" itself
def fm.pct(fuel: Nat, bs: List<&2, U32>) -> List<&2, U32>:
  match fuel bs:
    case 0n x:
      []
    case 1n+p Nil{}:
      []
    case 1n+p Con{+b, +t}:
      fm.pct.at(U32.is_eq(b, 37), b, t, r => fm.pct(p, r))

def fm.dec(+bs: List<&2, U32>) -> List<&2, U32>:
  fm.pct(U32.to_nat((fm.len(bs, 0) + 1 : U32)), bs)

def fm.q.pair(p: fm.Two) -> fm.Field:
  match p:
    case fm.Two{k, v}:
      fm.Field{fm.dec(k), fm.dec(fm.tail(v))}

def fm.q.at(p: fm.Two, more: List<&2, U32> -> List<&2, fm.Field>) -> List<&2, fm.Field>:
  match p:
    case fm.Two{x, rest}:
      fm.q.pair(fm.brk(x, 61, 61)) <> more(fm.tail(rest))

def fm.q.go(fuel: Nat, bs: List<&2, U32>) -> List<&2, fm.Field>:
  match fuel bs:
    case 0n x:
      []
    case 1n+p Nil{}:
      []
    case 1n+p Con{+b, +t}:
      fm.q.at(fm.brk(b <> t, 38, 59), r => fm.q.go(p, r))

def fm.q.drop(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{+b, +t}:
      Bool.pick(List<&2, U32>, U32.is_eq(b, 63), t, b <> t)

# parseSimpleQuery: a leading "?" off, fields between "&"s and ";"s (an
# empty one too), each cut at its first "=" and %-decoded; no "=": ""
def fm.query(+bs: List<&2, U32>) -> List<&2, fm.Field>:
  fm.q.go(U32.to_nat((fm.len(bs, 0) + 1 : U32)), fm.q.drop(bs))

# A part's header (parseContentDispositionAttrs)
# ----------------------------------------------

def fm.app(a: List<&2, U32>, b: List<&2, U32>) -> List<&2, U32>:
  List.append(&2, U32, a, b)

def fm.take1(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{b, t}:
      [b]

# the rest of a quoted value: up to its closing quote, "\" taking the byte
# after it as it is
def fm.cd.quoted.at(p: fm.Two, +acc: List<&2, U32>, more: List<&2, U32> -> List<&2, U32> -> fm.Two) -> fm.Two:
  match p:
    case fm.Two{+pre, Con{+c, +r}}:
      W.wr.if(fm.Two, U32.is_eq(c, 34), u => fm.Two{fm.app(acc, pre), r}, u => more(fm.app(acc, fm.app(pre, fm.take1(r))), fm.tail(r)))
    case fm.Two{pre, Nil{}}:
      fm.Two{fm.app(acc, pre), []}

def fm.cd.quoted(fuel: Nat, bs: List<&2, U32>, acc: List<&2, U32>) -> fm.Two:
  match fuel:
    case 0n:
      fm.Two{acc, bs}
    case 1n+p:
      fm.cd.quoted.at(fm.brk(bs, 34, 92), acc, a => r => fm.cd.quoted(p, r, a))

def fm.cd.value.at(d: List<&2, U32>) -> fm.Two:
  match d:
    case Con{+c, +t}:
      W.wr.if(fm.Two, U32.is_eq(c, 34), u => fm.cd.quoted(U32.to_nat((fm.len(t, 0) + 1 : U32)), t, []), u => fm.brk(c <> t, 59, 61))
    case Nil{}:
      fm.Two{[], []}

# a value: quoted, or up to the next ";" or "="
def fm.cd.value(bs: List<&2, U32>) -> fm.Two:
  fm.cd.value.at(fm.drop.sp(bs))

# a token's pair, and what follows it
type fm.PR is Data:
  fm.PR{p: fm.Two, rest: List<&2, U32>}

def fm.cd.pr(+tok: List<&2, U32>, v: fm.Two) -> fm.PR:
  match v:
    case fm.Two{val, rest}:
      fm.PR{fm.Two{tok, val}, fm.tail(rest)}

def fm.cd.emit(pr: fm.PR, more: List<&2, U32> -> List<&2, fm.Two>) -> List<&2, fm.Two>:
  match pr:
    case fm.PR{p, rest}:
      p <> more(rest)

def fm.cd.at(p: fm.Two, more: List<&2, U32> -> List<&2, fm.Two>) -> List<&2, fm.Two>:
  match p:
    case fm.Two{+tok, Nil{}}:
      [fm.Two{tok, []}]
    case fm.Two{+tok, Con{+c, +r}}:
      fm.cd.emit(W.wr.if(fm.PR, U32.is_eq(c, 61), u => fm.cd.pr(tok, fm.cd.value(r)), u => fm.PR{fm.Two{tok, []}, r}), more)

# parseContentDispositionAttrs: tokens, each with its value after "=" (""
# none), between ";"s
def fm.cd(fuel: Nat, bs: List<&2, U32>) -> List<&2, fm.Two>:
  match fuel bs:
    case 0n x:
      []
    case 1n+p Nil{}:
      []
    case 1n+p Con{+b, +t}:
      fm.cd.at(fm.brk(fm.drop.sp(b <> t), 59, 61), r => fm.cd(p, r))

def fm.cd.attrs(+bs: List<&2, U32>) -> List<&2, fm.Two>:
  fm.cd(U32.to_nat((fm.len(bs, 0) + 1 : U32)), bs)

# parsePair: a header line's name (up to its first ":") and value (after
# it, leading spaces off)
def fm.pair.of(p: fm.Two) -> fm.Two:
  match p:
    case fm.Two{k, v}:
      fm.Two{k, fm.drop.sp(fm.tail(v))}

def fm.pairs(ls: List<&2, List<&2, U32>>) -> List<&2, fm.Two>:
  match ls:
    case Nil{}:
      []
    case Con{l, t}:
      fm.pair.of(fm.brk(l, 58, 58)) <> fm.pairs(t)

# the first header of that name, its case aside (CI)
def fm.hdr(hs: List<&2, fm.Two>, +k: List<&2, U32>) -> Maybe<&2, List<&2, U32>>:
  match hs:
    case Nil{}:
      None{}
    case Con{fm.Two{+a, +v}, t}:
      W.wr.if(Maybe<&2, List<&2, U32>>, fm.ci.eq(a, k), u => Some{v}, u => fm.hdr(t, k))

# what a part is, by its headers
type fm.Part is Data:
  fm.Skip{}
  fm.Param{name: List<&2, U32>}
  fm.Upload{name: List<&2, U32>, filename: List<&2, U32>, ctype: List<&2, U32>}

def fm.part.file(name: List<&2, U32>, f: Maybe<&2, List<&2, U32>>, ct: Maybe<&2, List<&2, U32>>) -> fm.Part:
  match f:
    case None{}:
      fm.Param{name}
    case Some{fname}:
      fm.Upload{name, fname, Maybe.default(&2, List<&2, U32>, ct, fm.bytes("application/octet-stream"))}

def fm.part.named(+attrs: List<&2, fm.Two>, ct: Maybe<&2, List<&2, U32>>, n: Maybe<&2, List<&2, U32>>) -> fm.Part:
  match n:
    case None{}:
      fm.Skip{}
    case Some{name}:
      fm.part.file(name, fm.lookup(attrs, fm.bytes("filename")), ct)

def fm.part.attrs(+attrs: List<&2, fm.Two>, ct: Maybe<&2, List<&2, U32>>) -> fm.Part:
  fm.part.named(attrs, ct, fm.lookup(attrs, fm.bytes("name")))

def fm.part.cd(m: Maybe<&2, List<&2, U32>>, ct: Maybe<&2, List<&2, U32>>) -> fm.Part:
  match m:
    case None{}:
      fm.Skip{}
    case Some{cd}:
      fm.part.attrs(fm.cd.attrs(cd), ct)

def fm.part(+hs: List<&2, fm.Two>) -> fm.Part:
  fm.part.cd(fm.hdr(hs, fm.bytes("content-disposition")), fm.hdr(hs, fm.bytes("content-type")))

# A part's header lines (takeLine, takeLines')
# --------------------------------------------

def fm.nil(bs: List<&2, U32>) -> Bool:
  match bs:
    case Nil{}:
      True{}
    case Con{b, t}:
      False{}

def fm.over(+n: U32, m: Maybe<&2, U32>) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{+x}:
      U32.is_gt(n, x)

# a line: its bytes ("\r" at its end off) and what follows its "\n", and how
# many bytes it took with its "\n"; none before the end (what is left is
# left for what reads next); or one over its length (431)
type fm.Line is Data:
  fm.Got{line: List<&2, U32>, rest: List<&2, U32>, used: U32}
  fm.Eof{}
  fm.Big{}

def fm.line.at(none: Bool, +n: U32, l: List<&2, U32>, r: List<&2, U32>, +eof: Bool, +max: Maybe<&2, U32>) -> fm.Line:
  match none:
    case True{}:
      Bool.pick(fm.Line, eof && Bool.not(fm.over(n, max)), fm.Eof{}, fm.Big{})
    case False{}:
      Bool.pick(fm.Line, fm.over(n, max), fm.Big{}, fm.Got{fm.kill.cr(l), fm.tail(r), (n + 1 : U32)})

def fm.line.of(p: fm.Two, +eof: Bool, +max: Maybe<&2, U32>) -> fm.Line:
  match p:
    case fm.Two{+l, +r}:
      fm.line.at(fm.nil(r), fm.len(l, 0), l, r, eof, max)

# takeLine, on bytes read from where it starts (eof: they run to the body's
# end; else they run far enough that a line not ended in them is too long)
def fm.line(bs: List<&2, U32>, +eof: Bool, +max: Maybe<&2, U32>) -> fm.Line:
  fm.line.of(fm.brk(bs, 10, 10), eof, max)

# header lines: the lines, and how many bytes they took with the empty line
# that ends them; or a line too long (431), or too many lines (500)
type fm.Hs is Data:
  fm.Hs{lines: List<&2, List<&2, U32>>, used: U32}
  fm.HBig{}
  fm.HMany{}

def fm.lines.at(l: fm.Line, +acc: List<&2, List<&2, U32>>, +used: U32, more: List<&2, U32> -> fm.Hs) -> fm.Hs:
  match l:
    case fm.Big{}:
      fm.HBig{}
    case fm.Eof{}:
      fm.Hs{List.reverse(&2, List<&2, U32>, acc), used}
    case fm.Got{+line, rest, +u}:
      W.wr.if(fm.Hs, fm.nil(line), x => fm.Hs{List.reverse(&2, List<&2, U32>, acc), (used + u : U32)}, x => more(rest))

def fm.lines.chk(many: Bool, l: fm.Line, +acc: List<&2, List<&2, U32>>, +used: U32, more: List<&2, U32> -> fm.Hs) -> fm.Hs:
  match many:
    case True{}:
      fm.HMany{}
    case False{}:
      fm.lines.at(l, acc, used, more)

def fm.got.line(l: fm.Line) -> List<&2, U32>:
  match l:
    case fm.Got{line, r, u}:
      line
    case x:
      []

def fm.got.used(l: fm.Line) -> U32:
  match l:
    case fm.Got{line, r, +u}:
      u
    case x:
      0

def fm.lines.step(+l: fm.Line, +n: U32, +acc: List<&2, List<&2, U32>>, +used: U32, +max: Maybe<&2, U32>, more: List<&2, U32> -> U32 -> List<&2, U32> -> fm.Hs) -> fm.Hs:
  fm.lines.chk(fm.over(n, max), l, acc, used, r => more(fm.got.line(l), fm.got.used(l), r))

# takeLines': lines up to an empty one, `n` read so far (more than `max`
# read is thrown before the next is)
def fm.lines(fuel: Nat, bs: List<&2, U32>, +n: U32, +acc: List<&2, List<&2, U32>>, +used: U32, +eof: Bool, +len: Maybe<&2, U32>, +max: Maybe<&2, U32>) -> fm.Hs:
  match fuel:
    case 0n:
      fm.HMany{}
    case 1n+p:
      fm.lines.step(fm.line(bs, eof, len), n, acc, used, max, l => u => r => fm.lines(p, r, (n + 1 : U32), l <> acc, (used + u : U32), eof, len, max))

# a part's head: none (the form ends), thrown, or its headers and how many
# bytes the boundary's line and they took
type fm.Head is Data:
  fm.HEnd{}
  fm.HThrow{code: U32}
  fm.HPart{hs: List<&2, fm.Two>, used: U32}

def fm.o.line(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      l

def fm.o.lines(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      ls

def fm.o.key(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      k

def fm.o.files(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      fs

def fm.o.file(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      f

def fm.o.parms(o: fm.Opts) -> Maybe<&2, U32>:
  match o:
    case fm.Opts{k, fs, f, p, ls, l}:
      p

def fm.head.hs(h: fm.Hs, +u: U32) -> fm.Head:
  match h:
    case fm.HBig{}:
      fm.HThrow{431}
    case fm.HMany{}:
      fm.HThrow{500}
    case fm.Hs{+ls, +u2}:
      Bool.pick(fm.Head, List.is_empty(&2, List<&2, U32>, ls), fm.HEnd{}, fm.HPart{fm.pairs(ls), (u + u2 : U32)})

def fm.head.at(l: fm.Line, +eof: Bool, +o: fm.Opts) -> fm.Head:
  match l:
    case fm.Big{}:
      fm.HThrow{431}
    case fm.Eof{}:
      fm.HEnd{}
    case fm.Got{x, rest, +u}:
      fm.head.hs(fm.lines(U32.to_nat((Maybe.default(&2, U32, fm.o.lines(o), 4000) + 3 : U32)), rest, 0, [], 0, eof, fm.o.line(o), fm.o.lines(o)), u)

# the boundary's line skipped, then the part's header lines
def fm.head(bs: List<&2, U32>, +eof: Bool, +o: fm.Opts) -> fm.Head:
  fm.head.at(fm.line(bs, eof, fm.o.line(o)), eof, o)

# how far a head may reach before it is thrown: the boundary's line and
# the lines a part may have, with room for one more
def fm.window(+o: fm.Opts) -> U32:
  U32.mul((Maybe.default(&2, U32, fm.o.lines(o), 128) + 3 : U32), (Maybe.default(&2, U32, fm.o.line(o), 32766) + 1 : U32))

# The body on disk
# ----------------

def fm.read.got(r: File & Result<&1, &1, U32 & String, List<&2, U32>>) -> IO(File & List<&2, U32>):
  match r:
    case (f, Done{bs}):
      IO.pure(File & List<&2, U32>, (f, bs))
    case (f, Fail{e}):
      IO.pure(File & List<&2, U32>, (f, []))

# n bytes from off (fewer at the end)
def fm.read.at(f: File, +off: U32, +n: U32) -> IO(File & List<&2, U32>):
  do IO<File & List<&2, U32>>:
    r : File & Result<&1, &1, U32 & String, List<&2, U32>> <- File.read_at(f, off, n)
    fm.read.got(r)

# Where the boundaries are: the body read in pieces, 16 at a time, the
# pieces searched at once (each a parallel call: they are the same size,
# and none needs another's answer); a piece is read with the bytes a
# boundary that begins in it may run into
# ------------------------------------------------------------------------

def fm.push(h: Bool, +i: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match h:
    case True{}:
      i <> acc
    case False{}:
      acc

def fm.hit.at(same: Bool, more: Unit -> Bool) -> Bool:
  match same:
    case True{}:
      more(Unit{})
    case False{}:
      False{}

# whether bd begins bs
def fm.hit(bd: List<&2, U32>, bs: List<&2, U32>) -> Bool:
  match bd bs:
    case Nil{} x:
      True{}
    case Con{x, u} Nil{}:
      False{}
    case Con{+x, u} Con{+y, t}:
      fm.hit.at(U32.is_eq(x, y), z => fm.hit(u, t))

def fm.acc.at(cand: Bool, +t: List<&2, U32>, +bd: List<&2, U32>, +i: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match cand:
    case True{}:
      fm.push(fm.hit(bd, t), i, acc)
    case False{}:
      acc

# fm.find's loop; past: the byte before was the last to take (its n was
# 0). The stop is a match on a parameter, no closure: a byte costs no
# closure's application (that was 60% of a 1 MiB upload's time)
def fm.find.go(bs: List<&2, U32>, past: Bool, +b0: U32, +bd: List<&2, U32>, +i: U32, +n: U32, acc: List<&2, U32>) -> List<&2, U32>:
  match bs past:
    case x True{}:
      List.reverse(&2, U32, acc)
    case Nil{} False{}:
      List.reverse(&2, U32, acc)
    case Con{+b, +t} False{}:
      fm.find.go(t, U32.is_eq(n, 0), b0, bd, (i + 1 : U32), (n - 1 : U32), fm.acc.at(U32.is_eq(b, b0), t, bd, i, acc))

# where b0 and then bd begin in bs, among its first n bytes (i: where bs
# begins in the body)
def fm.find(bs: List<&2, U32>, +b0: U32, +bd: List<&2, U32>, +i: U32, +n: U32, acc: List<&2, U32>) -> List<&2, U32>:
  fm.find.go(bs, False{}, b0, bd, i, n, acc)

# a list made again, its own (a lane reads it without touching another's)
def fm.copy(bs: List<&2, U32>) -> List<&2, U32>:
  match bs:
    case Nil{}:
      []
    case Con{+b, t}:
      (b + 0 : U32) <> fm.copy(t)

type fm.T is Data:
  fm.Leaf{off: U32, bs: List<&2, U32>}
  fm.Node{l: fm.T, r: fm.T}

def fm.search(t: fm.T, +b0: U32, +bd: List<&2, U32>, +n: U32) -> List<&2, U32>:
  match t:
    case fm.Leaf{+off, bs}:
      fm.find(bs, b0, fm.copy(bd), off, n, [])
    case fm.Node{l, r}:
      a b = fm.search(l, b0, bd, n) fm.search(r, b0, bd, n)
      List.append(&2, U32, a, b)

type fm.G is Data:
  fm.G{t: fm.T, end: U32}

def fm.g.of(r: File & List<&2, U32>, +off: U32, +size: U32) -> IO(File & fm.G):
  match r:
    case (f, bs):
      IO.pure(File & fm.G, (f, fm.G{fm.Leaf{off, bs}, (off + size : U32)}))

def fm.g.then(a: File & fm.G, more: File -> fm.T -> U32 -> IO(File & fm.G)) -> IO(File & fm.G):
  match a:
    case (f, fm.G{l, +e}):
      more(f, l, e)

# 2^k pieces of `size` bytes (each read with `extra` more) from off, as a
# tree; past the body's end (`all`) a piece is empty
def fm.tree(+k: Nat, f: File, +off: U32, +size: U32, +extra: U32, +all: U32) -> IO(File & fm.G):
  match k:
    case 0n:
      do IO<File & fm.G>:
        r : File & List<&2, U32> <- fm.read.at(f, off, Bool.pick(U32, U32.is_lt(off, all), U32.min((size + extra : U32), (all - off : U32)), 0))
        fm.g.of(r, off, size)
    case 1n+p:
      do IO<File & fm.G>:
        a : File & fm.G <- fm.tree(p, f, off, size, extra, all)
        fm.g.then(a, g => l => e => IO.bind(File & fm.G, File & fm.G, fm.tree(p, g, e, size, extra, all), x => fm.g.then(x, h => r => e2 => IO.pure(File & fm.G, (h, fm.G{fm.Node{l, r}, e2})))))

def fm.scan.got(r: File & fm.G, +b0: U32, +bd: List<&2, U32>, +size: U32, acc: List<&2, U32>, more: File -> U32 -> List<&2, U32> -> IO(File & List<&2, U32>)) -> IO(File & List<&2, U32>):
  match r:
    case (f, fm.G{t, +e}):
      more(f, e, List.append(&2, U32, acc, fm.search(t, b0, bd, size)))

def fm.scan.at(done: Bool, f: File, acc: List<&2, U32>, more: File -> List<&2, U32> -> IO(File & List<&2, U32>)) -> IO(File & List<&2, U32>):
  match done:
    case True{}:
      IO.pure(File & List<&2, U32>, (f, acc))
    case False{}:
      more(f, acc)

# the batches from off on, up to `all`
def fm.scan.go(fuel: Nat, f: File, +off: U32, +all: U32, +b0: U32, +bd: List<&2, U32>, acc: List<&2, U32>) -> IO(File & List<&2, U32>):
  match fuel:
    case 0n:
      IO.pure(File & List<&2, U32>, (f, acc))
    case 1n+p:
      fm.scan.at(U32.is_ge(off, all), f, acc, g => ac => IO.bind(File & fm.G, File & List<&2, U32>, fm.tree(4n, g, off, 524288, fm.len(bd, 0), all), r => fm.scan.got(r, b0, bd, 524288, ac, h => e => a => fm.scan.go(p, h, e, all, b0, bd, a))))

def fm.scan.of(f: File, +all: U32, bound: List<&2, U32>) -> IO(File & List<&2, U32>):
  match bound:
    case Nil{}:
      IO.pure(File & List<&2, U32>, (f, []))
    case Con{+b0, +bd}:
      fm.scan.go(U32.to_nat((U32.div(all, 8388608) + 2 : U32)), f, 0, all, b0, bd, [])

# every place a boundary ("--" and its own bytes) begins in the body's
# first `all` bytes, in order (overlapping ones too)
def fm.scan(f: File, +all: U32, bound: List<&2, U32>) -> IO(File & List<&2, U32>):
  fm.scan.of(f, all, bound)

# The parts
# ---------

# where the parse is: the next byte, how many files and how many bytes of
# fields so far, the fields and files (newest first), the boundaries not
# passed yet
type fm.St is Data:
  fm.St{pos: U32, nfiles: U32, parms: U32, fields: List<&2, fm.Field>, files: List<&2, fm.File>, occ: List<&2, U32>}

type fm.Step is Data:
  fm.Stop{form: fm.Form}
  fm.Next{st: fm.St}

def fm.stop(fields: List<&2, fm.Field>, files: List<&2, fm.File>, +thrown: U32) -> fm.Step:
  fm.Stop{fm.Form{List.reverse(&2, fm.Field, fields), List.reverse(&2, fm.File, files), thrown}}

def fm.if(b: Bool, f: File, t: File -> IO(File & fm.Step), e: File -> IO(File & fm.Step)) -> IO(File & fm.Step):
  match b:
    case True{}:
      t(f)
    case False{}:
      e(f)

def fm.ret(f: File, s: fm.Step) -> IO(File & fm.Step):
  IO.pure(File & fm.Step, (f, s))

# the boundaries from d on
def fm.from(occ: List<&2, U32>, +d: U32) -> List<&2, U32>:
  match occ:
    case Nil{}:
      []
    case Con{+q, +t}:
      W.wr.if(List<&2, U32>, U32.is_lt(q, d), u => fm.from(t, d), u => q <> t)

# the bytes a part from d is counted to have read: up to its boundary and
# what follows it in warp's piece (taken as 16384 bytes), or to the end
def fm.used(occ: List<&2, U32>, +d: U32, +size: U32) -> U32:
  match occ:
    case Nil{}:
      (size - d : U32)
    case Con{+q, t}:
      ((q - d : U32) + U32.min((size - q : U32), 16384) : U32)

# where a part's bytes end: its boundary, or the end
def fm.end(occ: List<&2, U32>, +size: U32) -> U32:
  match occ:
    case Nil{}:
      size
    case Con{+q, t}:
      q

def fm.found(occ: List<&2, U32>) -> Bool:
  match occ:
    case Nil{}:
      False{}
    case Con{q, t}:
      True{}

# after a part: on past its boundary, or the form ends with it
def fm.after(occ: List<&2, U32>, +blen: U32, +nfiles: U32, +parms: U32, fields: List<&2, fm.Field>, files: List<&2, fm.File>) -> fm.Step:
  match occ:
    case Nil{}:
      fm.stop(fields, files, 0)
    case Con{+q, t}:
      fm.Next{fm.St{(q + blen : U32), nfiles, parms, fields, files, t}}

# killCRLF of bytes (reversed): a last "\n" off, then a last "\r"
def fm.kill.rev(rev: List<&2, U32>) -> List<&2, U32>:
  match rev:
    case Nil{}:
      []
    case Con{+a, +t}:
      Bool.pick(List<&2, U32>, U32.is_eq(a, 10), fm.drop.last(t, 13), a <> t)

def fm.kill.crlf(bs: List<&2, U32>) -> List<&2, U32>:
  fm.rev(fm.kill.rev(fm.rev(bs)))

# how many bytes killCRLF takes off the end of these
def fm.kill.n(+bs: List<&2, U32>) -> U32:
  (fm.len(bs, 0) - fm.len(fm.kill.crlf(bs), 0) : U32)

def fm.value(bs: List<&2, U32>, found: Bool) -> List<&2, U32>:
  match found:
    case True{}:
      fm.kill.crlf(bs)
    case False{}:
      bs

def fm.param.add(f: File, +name: List<&2, U32>, +v: List<&2, U32>, occ: List<&2, U32>, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>) -> IO(File & fm.Step):
  fm.ret(f, Bool.pick(fm.Step, fm.over(((parms + fm.len(name, 0) : U32) + fm.len(v, 0) : U32), fm.o.parms(o)), fm.stop(fields, files, 500), fm.after(occ, blen, nfiles, ((parms + fm.len(name, 0) : U32) + fm.len(v, 0) : U32), fm.Field{name, v} <> fields, files)))

def fm.param.got(r: File & List<&2, U32>, +name: List<&2, U32>, +found: Bool, occ: List<&2, U32>, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, fields: List<&2, fm.Field>, files: List<&2, fm.File>) -> IO(File & fm.Step):
  match r:
    case (f, bs):
      fm.param.add(f, name, fm.value(bs, found), occ, blen, o, nfiles, parms, fields, files)

# a field: its name's length, its bytes counted (413), then its bytes and
# the fields' total (500)
def fm.param(f: File, +name: List<&2, U32>, +occ: List<&2, U32>, +d: U32, +size: U32, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>) -> IO(File & fm.Step):
  fm.if(fm.over(fm.len(name, 0), fm.o.key(o)), f, g => fm.ret(g, fm.stop(fields, files, 500)), g =>
  fm.if(fm.over(fm.used(occ, d, size), fm.o.parms(o)), g, h => fm.ret(h, fm.stop(fields, files, 413)), h =>
    IO.bind(File & List<&2, U32>, File & fm.Step, fm.read.at(h, d, (fm.end(occ, size) - d : U32)), r => fm.param.got(r, name, fm.found(occ), occ, blen, o, nfiles, parms, fields, files))))

def fm.upload.got(r: File & List<&2, U32>, +name: List<&2, U32>, +fname: List<&2, U32>, +ct: List<&2, U32>, +occ: List<&2, U32>, +d: U32, +size: U32, +blen: U32, +nfiles: U32, +parms: U32, fields: List<&2, fm.Field>, files: List<&2, fm.File>) -> IO(File & fm.Step):
  match r:
    case (f, +bs):
      fm.ret(f, fm.after(occ, blen, (nfiles + 1 : U32), parms, fields, fm.File{name, fname, ct, d, ((fm.end(occ, size) - d : U32) - Bool.pick(U32, fm.found(occ), fm.kill.n(bs), 0) : U32)} <> files))

# a file: its name's length, the number of files, its bytes counted (413);
# its bytes stay where they are
def fm.upload(f: File, +name: List<&2, U32>, +fname: List<&2, U32>, +ct: List<&2, U32>, +occ: List<&2, U32>, +d: U32, +size: U32, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>) -> IO(File & fm.Step):
  fm.if(fm.over(fm.len(name, 0), fm.o.key(o)), f, g => fm.ret(g, fm.stop(fields, files, 500)), g =>
  fm.if(Bool.not(fm.over((nfiles + 1 : U32), fm.o.files(o))), g, h =>
    fm.if(fm.over(fm.used(occ, d, size), fm.o.file(o)), h, k => fm.ret(k, fm.stop(fields, files, 413)), k =>
      IO.bind(File & List<&2, U32>, File & fm.Step, fm.read.at(k, U32.max(d, (fm.end(occ, size) - 2 : U32)), U32.min(2, (fm.end(occ, size) - d : U32))), r => fm.upload.got(r, name, fname, ct, occ, d, size, blen, nfiles, parms, fields, files))),
    h => fm.ret(h, fm.stop(fields, files, 500))))

def fm.part.go(p: fm.Part, f: File, +d: U32, +size: U32, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>, +occ: List<&2, U32>) -> IO(File & fm.Step):
  match p:
    case fm.Skip{}:
      fm.ret(f, fm.after(occ, blen, nfiles, parms, fields, files))
    case fm.Param{+name}:
      fm.param(f, name, occ, d, size, blen, o, nfiles, parms, fields, files)
    case fm.Upload{+name, +fname, +ct}:
      fm.upload(f, name, fname, ct, occ, d, size, blen, o, nfiles, parms, fields, files)

def fm.step.part(hd: fm.Head, f: File, +pos: U32, +size: U32, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>, +occ: List<&2, U32>) -> IO(File & fm.Step):
  match hd:
    case fm.HEnd{}:
      fm.ret(f, fm.stop(fields, files, 0))
    case fm.HThrow{+c}:
      fm.ret(f, fm.stop(fields, files, c))
    case fm.HPart{+hs, +u}:
      fm.part.go(fm.part(hs), f, (pos + u : U32), size, blen, o, nfiles, parms, fields, files, fm.from(occ, (pos + u : U32)))

def fm.step.w(w: File & List<&2, U32>, +pos: U32, +size: U32, +blen: U32, +o: fm.Opts, +nfiles: U32, +parms: U32, +fields: List<&2, fm.Field>, +files: List<&2, fm.File>, +occ: List<&2, U32>) -> IO(File & fm.Step):
  match w:
    case (f, bs):
      fm.step.part(fm.head(bs, U32.is_ge((pos + fm.window(o) : U32), size), o), f, pos, size, blen, o, nfiles, parms, fields, files, occ)

# one part: its head read, then the part
def fm.step(f: File, st: fm.St, +size: U32, +blen: U32, +o: fm.Opts) -> IO(File & fm.Step):
  match st:
    case fm.St{+pos, +nfiles, +parms, +fields, +files, +occ}:
      IO.bind(File & List<&2, U32>, File & fm.Step, fm.read.at(f, pos, U32.min((size - pos : U32), fm.window(o))), w => fm.step.w(w, pos, size, blen, o, nfiles, parms, fields, files, occ))

def fm.mp.then(r: File & fm.Step, more: File -> fm.St -> IO(File & fm.Form)) -> IO(File & fm.Form):
  match r:
    case (f, fm.Stop{form}):
      IO.pure(File & fm.Form, (f, form))
    case (f, fm.Next{st}):
      more(f, st)

def fm.mp(fuel: Nat, f: File, st: fm.St, +size: U32, +blen: U32, +o: fm.Opts) -> IO(File & fm.Form):
  match fuel:
    case 0n:
      IO.pure(File & fm.Form, (f, fm.Form{[], [], 500}))
    case 1n+p:
      do IO<File & fm.Form>:
        r : File & fm.Step <- fm.step(f, st, size, blen, o)
        fm.mp.then(r, g => s => fm.mp(p, g, s, size, blen, o))

def fm.multi.got(r: File & List<&2, U32>, +size: U32, +blen: U32, +o: fm.Opts) -> IO(File & fm.Form):
  match r:
    case (f, occ):
      fm.mp(1000000n, f, fm.St{0, 0, 0, [], [], occ}, size, blen, o)

def fm.multi(f: File, +size: U32, +bound: List<&2, U32>, +o: fm.Opts) -> IO(File & fm.Form):
  do IO<File & fm.Form>:
    r : File & List<&2, U32> <- fm.scan(f, size, bound)
    fm.multi.got(r, size, fm.len(bound, 0), o)

def fm.url.got(r: File & List<&2, U32>) -> IO(File & fm.Form):
  match r:
    case (f, bs):
      IO.pure(File & fm.Form, (f, fm.Form{fm.query(bs), [], 0}))

def fm.url.at(big: Bool, f: File, +size: U32) -> IO(File & fm.Form):
  match big:
    case True{}:
      IO.pure(File & fm.Form, (f, fm.Form{[], [], 500}))
    case False{}:
      IO.bind(File & List<&2, U32>, File & fm.Form, fm.read.at(f, 0, size), r => fm.url.got(r))

# a query's fields: all of its bytes over the fields' total is thrown (500)
def fm.url(f: File, +size: U32, +o: fm.Opts) -> IO(File & fm.Form):
  fm.url.at(fm.over(size, fm.o.parms(o)), f, size)

def fm.closed(r: File & fm.Form) -> IO(fm.Form):
  match r:
    case (f, form):
      do IO<fm.Form>:
        File.close(f)
        return form

def fm.opened(r: Result<&1, &1, U32 & String, File>, +size: U32, k: fm.Kind, +o: fm.Opts) -> IO(fm.Form):
  match r k:
    case Fail{e} x:
      IO.pure(fm.Form, fm.Form{[], [], 500})
    case Done{f} fm.Not{}:
      fm.closed((f, fm.Form{[], [], 0}))
    case Done{f} fm.Url{}:
      IO.bind(File & fm.Form, fm.Form, fm.url(f, size, o), x => fm.closed(x))
    case Done{f} fm.Multi{bd}:
      IO.bind(File & fm.Form, fm.Form, fm.multi(f, size, List.append(&2, U32, [45, 45], bd), o), x => fm.closed(x))

# the form of a body of `size` bytes kept in the file at `path`, of that
# kind (no form: nothing in it; a file that will not open: thrown, 500)
def fm.parse(path: String, +size: U32, k: fm.Kind, +o: fm.Opts) -> IO(fm.Form):
  do IO<fm.Form>:
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
    fm.opened(r, size, k, o)

# A file's bytes saved
# --------------------

def fm.save.wrote(r: File & Result<&1, &1, U32 & String, Unit>, src: File, more: File -> File -> IO(Bool)) -> IO(Bool):
  match r:
    case (g, Done{u}):
      more(src, g)
    case (g, Fail{e}):
      do IO<Bool>:
        File.close(src)
        File.close(g)
        return False{}

def fm.save.got(r: File & Result<&1, &1, U32 & String, List<&2, U32>>, dst: File, more: File -> File -> IO(Bool)) -> IO(Bool):
  match r:
    case (f, Done{bs}):
      IO.bind(File & Result<&1, &1, U32 & String, Unit>, Bool, File.write_bytes(dst, bs), w => fm.save.wrote(w, f, more))
    case (f, Fail{e}):
      do IO<Bool>:
        File.close(f)
        File.close(dst)
        return False{}

def fm.save.at(done: Bool, src: File, dst: File, +off: U32, +left: U32, more: File -> File -> IO(Bool)) -> IO(Bool):
  match done:
    case True{}:
      do IO<Bool>:
        File.close(src)
        File.close(dst)
        return True{}
    case False{}:
      IO.bind(File & Result<&1, &1, U32 & String, List<&2, U32>>, Bool, File.read_at(src, off, U32.min(left, 4194304)), r => fm.save.got(r, dst, more))

# `left` bytes from off, 4 MB at a time
def fm.save.go(fuel: Nat, src: File, dst: File, +off: U32, +left: U32) -> IO(Bool):
  match fuel:
    case 0n:
      do IO<Bool>:
        File.close(src)
        File.close(dst)
        return False{}
    case 1n+p:
      fm.save.at(U32.is_eq(left, 0), src, dst, off, left, s => d => fm.save.go(p, s, d, (off + U32.min(left, 4194304) : U32), (left - U32.min(left, 4194304) : U32)))

def fm.save.dst(src: File, r: Result<&1, &1, U32 & String, File>, +off: U32, +size: U32) -> IO(Bool):
  match r:
    case Fail{e}:
      do IO<Bool>:
        File.close(src)
        return False{}
    case Done{dst}:
      fm.save.go(U32.to_nat((U32.div(size, 4194304) + 2 : U32)), src, dst, off, size)

def fm.save.src(r: Result<&1, &1, U32 & String, File>, +to: String, +off: U32, +size: U32) -> IO(Bool):
  match r:
    case Fail{e}:
      IO.pure(Bool, False{})
    case Done{src}:
      IO.bind(Result<&1, &1, U32 & String, File>, Bool, File.open(to, "w"), d => fm.save.dst(src, d, off, size))

# a file's bytes, from the body kept at `body`, written to `to` (made, or
# made again); whether they all were
def fm.save(+body: String, file: fm.File, +to: String) -> IO(Bool):
  match file:
    case fm.File{n, fn, ct, +off, +size}:
      IO.bind(Result<&1, &1, U32 & String, File>, Bool, File.open(body, "r"), r => fm.save.src(r, to, off, size))
