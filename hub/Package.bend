# bend-wire on the Bend hub: its pure modules, so that an import of any one
# (hhefesto-wire@VERSION/FILE.bend) finds it: Wire.bend (HTTP/1.1's
# requests and responses, as http-types, wai and warp), Url.bend (a URL's
# pieces, http-types' urlEncode, JavaScript's encodeURIComponent), Form.bend
# (a request's form, as wai-extra's parseRequestBodyEx), Ws.bend (a
# WebSocket's handshake and frames, RFC 6455); the laws in LAWS.bend,
# proved in PROOF.bend.
#
# Serve.bend (the server) runs on C effects (effs/wire.c), which the hub
# does not carry: take it, with the README and the probes, from
# https://github.com/hhefesto/bend-wire. Checked with Bend 2.0.39.
import Base
import ./Wire.bend as Wire
import ./Url.bend as Url
import ./Form.bend as Form
import ./Ws.bend as Ws
import ./LAWS.bend as LAWS
import ./PROOF.bend as PROOF
