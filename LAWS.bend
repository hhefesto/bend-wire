# Wire's laws: what a connection's bytes mean does not depend on how they
# come, and middlewares compose as functions do.

import Base
import ./Wire.bend as W
import ./Form.bend as F

# Where a head ends does not depend on how its bytes were cut into pieces:
# the bytes fed after a cut are the cut of all of them. So the server, which
# feeds each piece TCP gives it as it comes, reads what the bytes, whole,
# mean.
law feed_cut:
  for bs: List<&2, U32>
  for rev: List<&2, U32>
  for +seen: U32
  for cs: List<&2, U32>
  {W.wr.feed(W.wr.cut(bs, rev, seen), cs) == W.wr.cut(List.append(&2, U32, bs, cs), rev, seen) : W.wr.Cut}

# A whole head is found whatever bytes follow it, and they are left as they
# are: on a kept-alive connection the next request's bytes, pipelined or
# not, are not touched by this one's reading.
law head_then:
  for h: List<&2, U32>
  for bs: List<&2, U32>
  for whole: {W.wr.cut(h, [], 0) == W.wr.Head{h, []} : W.wr.Cut}
  {W.wr.cut(List.append(&2, U32, h, bs), [], 0) == W.wr.Head{h, bs} : W.wr.Cut}

# The body is its Content-Length's bytes, and what follows it is the next
# request's, whatever it is.
law body_then:
  for body: List<&2, U32>
  for rest: List<&2, U32>
  {W.wr.split(List.length(&2, U32, body), List.append(&2, U32, body, rest)) == (body, rest) : List<&2, U32> & List<&2, U32>}

# A query's fields are separated by "&" or ";", as http-types' parseQuery
# separates them; a value's "+" is a space; a field with no "=" has no
# value; the first of two fields of one name is the one read
law query_fields:
  {[W.wr.param(W.wr.query("a=1;b=2&c=3+4;d&a=5"), "b"), W.wr.param(W.wr.query("a=1;b=2&c=3+4;d&a=5"), "c"), W.wr.param(W.wr.query("a=1;b=2&c=3+4;d&a=5"), "d"), W.wr.param(W.wr.query("a=1;b=2&c=3+4;d&a=5"), "a")] == [Some{"2"}, Some{"3 4"}, None{}, Some{"1"}] : List<&2, Maybe<&2, String>>}

# A status line says http-types' phrase for its code ("" for a code it does
# not name), or the application's own (`:reason`), which is never written
# as a header
law head_reason:
  {[W.wr.head(403, [W.wr.H{"A", "b"}], 0, True{}), W.wr.head(406, [W.wr.H{"A", "b"}, W.wr.H{":reason", "XK-12"}], 0, True{}), W.wr.head(299, [], 2, False{})]
     == ["HTTP/1.1 403 Forbidden\r\nA: b\r\nContent-Length: 0\r\n\r\n", "HTTP/1.1 406 XK-12\r\nA: b\r\nContent-Length: 0\r\n\r\n", "HTTP/1.1 299 \r\nContent-Length: 2\r\nConnection: close\r\n\r\n"] : List<&2, String>}

# Middlewares: the identity and composition, a monoid (on every application
# and request: functions are equal when they agree)
law mid_id_left:
  for m: W.wr.Mid()
  for app: W.wr.App()
  for r: W.wr.Req
  {W.wr.mid.then(W.wr.mid.id(), m)(app)(r) == m(app)(r) : IO(W.wr.Resp)}

law mid_id_right:
  for m: W.wr.Mid()
  for app: W.wr.App()
  for r: W.wr.Req
  {W.wr.mid.then(m, W.wr.mid.id())(app)(r) == m(app)(r) : IO(W.wr.Resp)}

law mid_assoc:
  for f: W.wr.Mid()
  for g: W.wr.Mid()
  for h: W.wr.Mid()
  for app: W.wr.App()
  for r: W.wr.Req
  {W.wr.mid.then(W.wr.mid.then(f, g), h)(app)(r) == W.wr.mid.then(f, W.wr.mid.then(g, h))(app)(r) : IO(W.wr.Resp)}

# Where a multipart boundary ("--B" here: its first byte, then the rest)
# begins, among a piece's bytes up to n on (n + 1 of them), each where the
# piece starts in the body plus its place: every one found, in order; none
# past n; none for a boundary cut off by the piece's end; none in nothing;
# none where its first byte is another (x-B)
law form_find:
  {[F.fm.find([120, 45, 45, 66, 45, 45, 66, 122, 45, 45, 66, 45, 45], 45, [45, 66], 0, 100, []), F.fm.find([120, 45, 45, 66, 45, 45, 66, 122, 45, 45, 66, 45, 45], 45, [45, 66], 0, 4, []), F.fm.find([120, 45, 45, 66, 45, 45, 66, 122, 45, 45, 66, 45, 45], 45, [45, 66], 0, 3, []), F.fm.find([120, 45, 45, 66, 45, 45, 66, 122, 45, 45, 66, 45, 45], 45, [45, 66], 10, 100, []), F.fm.find([120, 45, 45, 66, 45, 45, 66, 122, 45, 45, 66, 45, 45], 45, [45, 66], 0, 0, []), F.fm.find([], 45, [45, 66], 0, 5, []), F.fm.find([120, 45, 66], 45, [45, 66], 0, 100, [])] == [[1, 4, 8], [1, 4], [1], [11, 14, 18], [], [], []] : List<&2, List<&2, U32>>}
