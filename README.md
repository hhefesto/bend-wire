# wire: HTTP/1.1 in Bend (http-types, wai, warp)

**What it means.** A request is its head (method, version, target, headers)
and its body; a response is a status, headers and a body. An application
means a function from requests to responses (`wr.App() = wr.Req ->
IO(wr.Resp)`); a middleware a function from applications to applications
(`wr.Mid()`), and middlewares compose as functions (`wr.mid.then`, identity
`wr.mid.id`). A connection means the sequence of requests its bytes are,
each answered as if alone.

**The machine.** `wr.cut` finds where a head ends one byte at a time, fed
pieces as TCP gives them (`wr.feed`); `wr.req` reads the head (wai's
`pathInfo`, %-decoding, query parameters as servant reads them: fields
separated by `&` or `;`, as http-types' `parseQuery`);
`wr.split` takes the body by its Content-Length and leaves the rest for the
next request. `Serve.bend` runs it: a computation per connection
(`IO.spawn`), requests read one after another on it (keep-alive, pipelined
ones too), each answered before the next is read; responses carry
Content-Length (and `Connection: close` when the request asked for it or
was HTTP/1.0); before a body is read the application may answer instead
(`pre`: a refusal, as Api.hs's bodyLimit middleware), and the connection
then ends; a body is text, bytes, or a range of a file sent in 64 KB
pieces; HEAD gets the head only. A status line's reason phrase is
http-types' for its code ("" for a code it does not name), or the
application's own (`wr.said`: a `:reason` header, never written as one, as
a WAI application says one with `mkStatus`).

**Laws** (`LAWS.bend`, proved in `PROOF.bend`, `--verdict` too):

- `feed_cut`: bytes fed in pieces are cut as when fed whole.
- `head_then`: a whole head is found whatever follows it, and what follows
  is left untouched (the next request's bytes on a kept-alive connection).
- `body_then`: the body is its Content-Length's bytes and what follows is the
  next request's.
- `query_fields`: a query's fields are separated by `&` or `;`, a value's
  `+` is a space, a field with no `=` has no value, the first of a name is
  the one read.
- `head_reason`: a status line says http-types' phrase for its code, or the
  application's own, which is not written as a header.
- `mid_id_left`, `mid_id_right`, `mid_assoc`: middlewares form a monoid.

Mutants (`./mutants.sh`): feed-forgets-seen, feed-drops-rest,
body-eats-next, id-answers-500, then-not-assoc, query-amp-only,
reason-header-sent, each caught.

**Outside Bend**: `effs/wire.c`, one call, getpeername(2) (`wr.peer`: Base
has no way to ask who is at the other end of a socket). `Serve.bend` uses
it, so it checks with SOME PROOFS FAIL; the laws import only `Wire.bend`.


## Url.bend: a URL's pieces (http-types' urlEncode, Data.Text's decodeUtf8')

`url.enc` writes a text as one path segment: RFC 3986's unreserved
characters as they are, every other byte of its UTF-8 as `%XX` (upper-case
hex), as http-types' `urlEncode False` and xpsOasis's `encodeSegment` do.
`url.dec` reads one back **strictly**, as `decodeSegment` does: a `%` not
followed by two hex digits, or bytes that are not UTF-8 (overlong, a
surrogate, past U+10FFFF, cut short), read as nothing (`wr.pct`, above, is
wai's lenient reading, for a server's request). `url.segs` is a path's
non-empty segments; `url.q` a query field's value (`+` a space, then
decoded); `url.id` an id's decimal digits as their canonical text ("007" is
"7"; anything else, nothing). `url.route` reads a path by a table of rows
(`url.Row{pattern, make}`: literal segments and captures): the first row
whose pattern the segments fit decides, as a Haskell `case` over the
segments does, so a row that fits and makes nothing is no route.

Every walk over a text is a tail call, a loop in JavaScript: a page runs
these in a browser, where an iPhone's stack is small. `probe/Url.bend`
checks them against worked values, natively and as JavaScript on a 256 KB
stack with a 200,000-character text (`checks.url`). No laws yet (`dec` of
`enc` is the identity: it wants UTF-8's encoding reasoned about).
Written for xpsOasis's page on bend-frp.

## This repository

Written for mugen-app (mugen's chat in a browser) as part of its Bend
backend, which replaced a Haskell one: a mention above of `backend/`,
`server/` or `server/test/compare.sh` is that app's. The libraries written
with it: [bend-route](https://github.com/hhefesto/bend-route), [bend-json](https://github.com/hhefesto/bend-json), [bend-files](https://github.com/hhefesto/bend-files), [bend-md](https://github.com/hhefesto/bend-md), [bend-sha2](https://github.com/hhefesto/bend-sha2), [bend-radix](https://github.com/hhefesto/bend-radix), [bend-text](https://github.com/hhefesto/bend-text), [bend-time](https://github.com/hhefesto/bend-time), [bend-entropy](https://github.com/hhefesto/bend-entropy), [bend-bcrypt](https://github.com/hhefesto/bend-bcrypt), [bend-bucket](https://github.com/hhefesto/bend-bucket).

**Using it.** Bend imports by path: clone this repository as `bend-wire/`
beside your code,
and import it: `import ../bend-wire/Wire.bend as X`. In a Nix build, copy the flake's
source (or its `packages.default`) there.
Its C effects (`effs/`) are built in by `bend FILE.bend -o BINARY` (clang).

**Checks** (`nix flake check`, with the pinned Bend 2.0.39):
`bend PROOF.bend --verdict` (its laws, rechecked by the BendTT kernel);
`./mutants.sh` (each mistake in `probe/mutants/` caught by the laws);
`bend FILE.bend --check-only` on each module.

**License**: MIT (`LICENSE`).
