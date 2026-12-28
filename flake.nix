{
  description = "bend-wire: HTTP/1.1 in Bend (http-types, wai, warp): requests read from a connection's bytes, applications and middlewares as functions; laws proved";

  inputs = {
    # the pinned Bend (2.0.39, with BendTT for --verdict), as mugen-app's
    bend-frp.url = "github:hhefesto/bend-frp";
    nixpkgs.follows = "bend-frp/nixpkgs";
  };

  outputs = inputs@{ self, nixpkgs, bend-frp, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;
      bend = bend-frp.packages.${system}.bend;
      # the libraries this one imports (../bend-NAME/), put beside it
      deps = [  ];
      modules = [ "Wire" "Url" "Form" "Ws" ];
      # modules over foreign (C) effects: the check names those defs, and
      # nothing else may fail
      foreign = [ "Serve" ];
      # run `script` in a writable copy of the source, its libraries beside it
      inSource = name: tools: script:
        pkgs.runCommand "bend-wire-${name}" { nativeBuildInputs = [ bend ] ++ tools; } ''
          export HOME=$TMPDIR BEND_NO_TELEMETRY=1
          mkdir w
          cp -r ${self} w/bend-wire
          ${lib.concatMapStrings (x: "cp -r ${inputs."bend-${x}"} w/bend-${x}\n") deps}
          chmod -R u+w w
          cd w/bend-wire
          ${script}
          touch $out
        '';
      # the package for the Bend hub, as `bend Package.bend --publish
      # hhefesto-wire@VERSION` takes it: hub/Package.bend (it imports every
      # pure module) beside them, the laws, their proofs and the LICENSE.
      # Serve.bend is not in it: its C effects (effs/) are not on the hub
      hub = pkgs.runCommand "bend-wire-hub" { } ''
        mkdir -p $out
        cp ${self}/hub/Package.bend ${self}/LICENSE $out/
        cp ${self}/{Wire,Url,Form,Ws,LAWS,PROOF}.bend $out/
      '';
    in {
      # the source, to put beside a Bend program as bend-wire/ (hub: the
      # package for the Bend hub)
      packages.${system} = {
        inherit hub;
        default = pkgs.runCommand "bend-wire" { } ''
          cp -r ${self} $out
          chmod u+w $out
          rm -f $out/flake.nix $out/flake.lock
        '';
      };

      checks.${system} = {
        # the hub package checks as it will be published, alone (an empty
        # BEND_LIB): its entry and all it imports, the proofs among them,
        # under --verdict; and it holds those files and no others
        hub = pkgs.runCommand "bend-wire-hub-check" { nativeBuildInputs = [ bend ]; } ''
          export HOME=$TMPDIR BEND_NO_TELEMETRY=1 BEND_LIB=$TMPDIR/lib
          mkdir $BEND_LIB
          cp -r ${hub} w
          chmod -R u+w w
          cd w
          bend Package.bend --verdict 2>&1 | tee ../log
          grep -qx 'ALL PROOFS CHECK' ../log
          find . -type f | sort | tee ../files
          test "$(wc -l < ../files)" = 8
          cp ../log $out
        '';
        # its laws, proved, rechecked by the BendTT kernel
        proofs = inSource "proofs" [ ] ''
          bend PROOF.bend --verdict 2>&1 | tee proof.log
          grep -qx 'ALL PROOFS CHECK' proof.log
        '';
        # each mistake in probe/mutants/ caught by the laws
        mutants = inSource "mutants" [ pkgs.bash pkgs.patch ] ''
          bash ./mutants.sh
        '';
        # Url.bend against worked values (probe/Url.bend), natively and as
        # JavaScript on a 256 KB stack (a page runs it in a browser: an
        # iPhone's stack is small)
        url = inSource "url" [ pkgs.nodejs ] ''
          bend probe/Url.bend | tee url.log
          grep -qx 'PASS: \([0-9]*\) / \1' url.log
          bend probe/Url.bend -o url.mjs > /dev/null
          js=$(node --stack-size=256 -e 'import(process.argv[1]).then((m) => console.log(m.default.report(), m.default.long("é界 a".repeat(50000))))' "$PWD/url.mjs")
          echo "js (256 KB stack): $js"
          [ "$js" = "$(cat url.log) long ok" ]
        '';
        # Ws.bend against worked values (probe/Ws.bend: SHA-1's and RFC
        # 6455's examples, frames read whole, in part and refused)
        ws = inSource "ws" [ ] ''
          bend probe/Ws.bend | tee ws.log
          grep -qx 'PASS: \([0-9]*\) / \1' ws.log
        '';
        # a WebSocket served (probe/Live.bend) to websocat: its ticks come,
        # its pings are answered, and the producer learns the client left
        live = inSource "live" [ pkgs.websocat pkgs.curl ] ''
          bend probe/Live.bend -o live
          ./live 3119 2> live.err &
          for i in $(seq 100); do curl -s -o /dev/null http://127.0.0.1:3119/ && break; sleep 0.1; done
          [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3119/tick)" = 400 ]
          (sleep 4 | timeout 2 websocat -v --ping-interval 1 ws://127.0.0.1:3119/tick > ws.out 2> ws.err) || true
          sleep 1
          kill %1 || true
          cat ws.out
          grep -qx 'tick 1' ws.out && grep -qx 'tick 5' ws.out
          grep -q 'Received a pong' ws.err
          # (the 400's producer is gone after its first tick; the socket's
          # after its fifth or later)
          grep -q '^gone after tick \([5-9]\|[1-9][0-9]\)$' live.err
        '';
        modules = inSource "modules" [ ] (lib.concatMapStrings (m: ''
          echo "== ${m}"
          bend ${m}.bend --check-only 2>&1 | tee m.log
          grep -q 'ALL PROOFS CHECK' m.log
        '') modules + lib.concatMapStrings (m: ''
          echo "== ${m} (foreign effects)"
          bend ${m}.bend --check-only 2>&1 | tee m.log || true
          grep -q '^defs that depend on foreign effects: ' m.log
          ! grep -v -e '^SOME PROOFS FAIL$' -e '^Error: [0-9]* defs\? rel[a-z]* on unsafe or foreign code:$' \
            -e '^defs that depend on foreign effects: ' m.log
        '') foreign);
      };
    };
}
