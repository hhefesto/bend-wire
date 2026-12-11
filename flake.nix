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
      modules = [ "Wire" "Url" "Form" ];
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
    in {
      # the source, to put beside a Bend program as bend-wire/
      packages.${system}.default = pkgs.runCommand "bend-wire" { } ''
        cp -r ${self} $out
        chmod u+w $out
        rm -f $out/flake.nix $out/flake.lock
      '';

      checks.${system} = {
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
