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

**A body kept on disk.** `wr.serve.with` takes a `pre` in IO that says,
for each request before its body is read, a `wr.Pre`: read it into memory
(`wr.Read`, up to the server's `max`), answer it unread (`wr.Answer`: the
connection then ends), or keep it in a file (`wr.Spool{path, cap, over}`):
a body up to `cap` bytes goes to `path` (opened with "x": a file already
there is no spool) in pieces as they come, never in memory whole; one over
`cap` is answered `over`, unread. The application then gets the request
with an empty body and the file's place in a header, `x-wire-spool: PATH`
(with `x-wire-spool-failed: 1` when the file could not be made or written,
or the connection ended first); headers of those names a client sent are
dropped. The file is the application's to remove. `wr.serve` is
`wr.serve.with` whose `pre` only answers or reads. Not parallel: one
connection's bytes come in order (150 MB spooled in about 3 s).
`probe/Spool.bend` is a server to try it on.


## Form.bend: a request's form (wai-extra's parseRequestBodyEx)

`fm.parse(path, size, kind, opts)` reads a form from a body in a file (the
spool): `application/x-www-form-urlencoded` as a query's fields,
`multipart/form-data` as wai-extra 3.1.18 reads it (servant-multipart
hands it the body): a line skipped, a part's header lines up to an empty
one, its Content-Disposition's `name` (none: the part is passed over) and
`filename` (a file; its Content-Type, or `application/octet-stream`), its
bytes up to the next `--BOUNDARY` after them less one line end. A file's
bytes stay in the body's file (`fm.File{.., off, size}`; `fm.save` copies
them out). wai-extra's limits (`fm.opts`, `defaultParseRequestBodyOptions`
with a file cap) are thrown as warp answers them: a line over its length
431, a part over its size 413, a name too long, too many files or header
lines, the fields' total over its limit 500. One measure is warp's alone:
how the body came in pieces (wai-extra counts a part's bytes per piece);
here what follows a part counts up to 16384 bytes (warp's buffer).

Where the boundaries are is found first: `fm.scan` reads the body in
batches of 16 pieces of 512 KB and searches the pieces in parallel (each
with its own copy of the boundary: a shared one would cost every lane
atomics); reading stays sequential (one file). 150 MB: about 2 s.
Checked against the Haskell (servant-multipart, wai-extra, warp) through
xpsOasis's server compare (its installers' uploads: fields missing,
repeated, not UTF-8, bodies cut short, sizes at and over the cap);
`probe/Form.bend` prints a body's form, `probe/Scan.bend` times the scan.


## Url.bend: a URL's pieces (http-types' urlEncode, Data.Text's decodeUtf8')

`url.enc` writes a text as one path segment: RFC 3986's unreserved
characters as they are, every other byte of its UTF-8 as `%XX` (upper-case
hex), as http-types' `urlEncode False` and xpsOasis's `encodeSegment` do.
`url.enc.component` is JavaScript's `encodeURIComponent`: the same, but
`! ' ( ) *` kept too (a query value or a wa.me link's text, byte for byte
what a browser writes).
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

`url.mailto(to, subject, body)` writes a mailto: link (RFC 6068): the
address with its `@` kept, the subject and the body as
`encodeURIComponent` writes them, the body's line breaks as `%0D%0A`, an
empty one left out; followed (bend-frp's `Visit`), it opens the reader's
mail app with them filled in, which is how a page with no server of its
own sends a contact form. `url.email.valid` is HTML's `<input
type=email>` rule (WHATWG's, the one jQuery Validation's `email` checks):
a local part of `` A-Z a-z 0-9 .!#$%&'*+/=?^_`{|}~- ``, an `@`, then labels of
1 to 63 letters, digits and `-` (not first or last) between dots; ASCII
only, no top-level domain asked for.

`url.disposition(header)` is the file name a `Content-Disposition` header
gives (RFC 6266): `filename*=UTF-8''...` %-decoded when it is there, else
`filename=...` without its quotes, nothing when neither is there or the
name is empty (aanalyzer-frontend-reflex's `dispositionFileName`; a
`filename*` that is not well-formed UTF-8 gives way to `filename`). With
bend-frp's `Fetched`, a page saves a download under the server's name.

Every walk over a text is a tail call, a loop in JavaScript: a page runs
these in a browser, where an iPhone's stack is small. `probe/Url.bend`
checks them against worked values, natively and as JavaScript on a 256 KB
stack with a 200,000-character text (`checks.url`). No laws yet (`dec` of
`enc` is the identity: it wants UTF-8's encoding reasoned about).
Written for xpsOasis's page on bend-frp.

## Ws.bend and wr.Ws: a WebSocket (RFC 6455)

A server's side of a WebSocket. `Ws.bend` is its bytes: `ws.key(req)`
reads an opening handshake (GET, HTTP/1.1, `Upgrade: websocket`,
`Connection: Upgrade` among its tokens, version 13, a key of 16 bytes in
base 64); `ws.accept(key)` is its `Sec-WebSocket-Accept` (base 64 of
SHA-1, both written here, small, for this alone); `ws.frame` and `ws.text`
write a server's frames (FIN, no mask); `ws.read(bytes, max)` reads a
client's first frame: whole, not yet whole (`ws.Need`), or refused with
the close code it calls for (`ws.Bad`: 1002 unmasked, a reserved bit or
opcode, a control frame fragmented or over 125 bytes; 1009 over `max`).

In `Serve.bend`, `pre` answers `wr.Ws{out, ping}` for a request it takes
for a handshake: not one is 400 (and `out` closed); one is 101, and the
connection is then the channel's: each String the application sends on
`out` (a `Chan(String)`) goes out as a text frame at once; a ping every
`ping` ms; the client's frames are read at most a second after they come
(a ping answered with its pong, a close with a close and the end, any
other dropped: the server never reads what a client says on it); the
application closing `out` closes the socket (1000). When the socket ends,
whatever ends it, `out` is closed, so the application's next `Chan.send`
on it fails: that is how a producer learns its client left.
`probe/Ws.bend` checks the bytes against SHA-1's and RFC 6455's worked
values (`checks.ws`); `probe/Live.bend` is a server of ticks that
`checks.live` runs against websocat (the ticks come, the pings are
answered, the producer learns the client left). Not parallel within a
socket (one loop waits on the channel, then reads the socket); each
socket is a computation of its own. Written for xpsOasis's live updates.

## From the Bend hub

`nix build .#hub` makes the package for the Bend hub (`checks.hub` checks
it alone, in an empty `BEND_LIB`, under --verdict): `hub/Package.bend`, its
entry, imports Wire.bend, Url.bend, Form.bend, Ws.bend and the laws and
their proofs (LAWS.bend, PROOF.bend), each at the path it has here.
Serve.bend runs on C effects (`effs/`), which the hub does not carry: take
it from here. To publish a version, in a writable copy of `nix build .#hub`:
`bend Package.bend --publish hhefesto-wire@VERSION` (after `bend login`),
then import it as

```python
import hhefesto-wire@VERSION/Url.bend as U
```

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
`checks.hub` (the hub package, alone);
`bend FILE.bend --check-only` on each module (Wire, Url, Form, Ws; Serve
with its foreign effect); the probes `ws` and `live`.

**License**: MIT (`LICENSE`).
