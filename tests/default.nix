{ pkgs }:
let
  locker = (import ../default.nix { inherit pkgs; }).standaloneLocker;
  utils = import ../utils.nix { inherit pkgs; };
  fixtureLock = {
    git = {};
    maven = {
      "test/excluded/1/excluded-1.jar".content = "unused classpath fixture";
      "test/excluded/1/excluded-1.pom".content = ''
        <project><modelVersion>4.0.0</modelVersion><groupId>test</groupId>
        <artifactId>excluded</artifactId><version>1</version><dependencies>
        <dependency><groupId>org.clojure</groupId><artifactId>clojure</artifactId>
        <version>[1.2.1],[1.3.0]</version></dependency></dependencies></project>
      '';
      "org/clojure/clojure/maven-metadata-private.xml".content = ''
        <metadata><groupId>org.clojure</groupId><artifactId>clojure</artifactId>
        <versioning><versions><version>1.2.1</version></versions></versioning></metadata>
      '';
      "org/clojure/clojure/maven-metadata-central.xml".content = ''
        <metadata><groupId>org.clojure</groupId><artifactId>clojure</artifactId>
        <versioning><versions><version>1.3.0</version><version>1.12.0</version>
        </versions></versioning></metadata>
      '';
    };
  };
  homeWith = homePkgs: lock:
    let lockPath = builtins.toFile "locker-test-lock.json" (builtins.toJSON lock);
    in import ../createHome.nix {
    pkgs = homePkgs;
    src = builtins.dirOf lockPath;
    lockfile = builtins.baseNameOf lockPath;
    mavenRepos = [ "https://repo.maven.apache.org/maven2/" "https://repo.clojars.org/" ];
    extraPrepInputs = [];
  };
  home = homeWith pkgs;
  fixtureHome = home fixtureLock;
  exampleMaven = (builtins.fromJSON (builtins.readFile ../example/deps.lock.json)).maven;
  resolverHome = home {
    git = {};
    maven = exampleMaven // fixtureLock.maven;
  };
  # A git dep whose prep alias needs the build.clj at its root, like tools.deps' tool-mode prep.
  # fetchgit returns the fixture tree, so the check needs no network.
  prepFixtureRev = "1111111111111111111111111111111111111111";
  prepHome = homeWith (pkgs // {
    fetchgit = { rev, ... }: assert rev == prepFixtureRev; ./prep-fixture;
  }) {
    git."test/prep-fixture/${prepFixtureRev}" = {
      url = "https://example.invalid/prep-fixture.git";
      rev = prepFixtureRev;
      sha256 = pkgs.lib.fakeSha256;
      common_dir = "https/example.invalid/prep-fixture";
      prep = { alias = "build"; fn = "compile"; };
    };
    maven = exampleMaven;
  };
  tagFixtureRev = "5bd074aa4fb11ed72335e7308f9acea177231608";
  tagEntry = {
    url = "https://example.invalid/tagged.git";
    rev = tagFixtureRev;
    sha256 = pkgs.lib.fakeSha256;
    common_dir = "https/example.invalid/tagged";
    # The empty tree, authored and committed by Fixture at epoch 0, with the message "Tagged fixture".
    commit_object = "dHJlZSA0YjgyNWRjNjQyY2I2ZWI5YTA2MGU1NGJmOGQ2OTI4OGZiZWU0OTA0CmF1dGhvciBGaXh0dXJlIDxmaXh0dXJlQGV4YW1wbGUuaW52YWxpZD4gMCArMDAwMApjb21taXR0ZXIgRml4dHVyZSA8Zml4dHVyZUBleGFtcGxlLmludmFsaWQ+IDAgKzAwMDAKClRhZ2dlZCBmaXh0dXJlCg==";
    tags = [ "v1" ];
  };
  tagHome = homeWith (pkgs // {
    fetchgit = { rev, ... }: assert rev == tagFixtureRev; ./tag-fixture;
  }) {
    git."test/tagged/${tagFixtureRev}" = tagEntry;
    maven = exampleMaven;
  };
  # As tagEntry, but with the time zone +05, which git fsck rejects and old imported histories hold.
  badTimezoneEntry = tagEntry // {
    rev = "06645f1a31f4f76dbb47c6746faf1e2050a5ecc8";
    commit_object = "dHJlZSA0YjgyNWRjNjQyY2I2ZWI5YTA2MGU1NGJmOGQ2OTI4OGZiZWU0OTA0CmF1dGhvciBGaXh0dXJlIDxmaXh0dXJlQGV4YW1wbGUuaW52YWxpZD4gMCArMDUKY29tbWl0dGVyIEZpeHR1cmUgPGZpeHR1cmVAZXhhbXBsZS5pbnZhbGlkPiAwICswNQoKSW1wb3J0ZWQgZml4dHVyZQo=";
  };
  # The home's ~/.gitlibs/_repos
  repoCache = git: (home { inherit git; maven = {}; }).entries.".gitlibs/_repos";
  newerClojure = pkgs.clojure.overrideAttrs (finalAttrs: _: {
    version = "1.12.6.1673";
    src = pkgs.fetchurl {
      url = "https://github.com/clojure/brew-install/releases/download/${finalAttrs.version}/clojure-tools-${finalAttrs.version}.tar.gz";
      hash = "sha256-/pGUhY511a8TwuKv+S1xBnTVvFEF8rQvkKfZTYLsAjw=";
    };
  });
  resolverCheck = clojure: immutableResult:
    let wrappedClojure = utils.wrapClojure resolverHome clojure;
    in pkgs.runCommand "locker-resolver-${clojure.version}-tests" {
      nativeBuildInputs = [ pkgs.python3 ];
      passthru = { inherit wrappedClojure clojure resolverHome; };
    } ''
      python ${./resolver.py} ${wrappedClojure}/bin/clojure ${pkgs.jdk}/bin/java \
        ${clojure}/bin/clojure ${resolverHome} ${immutableResult}
      touch $out
    '';
in {
  metadata = pkgs.runCommand "locker-metadata-tests" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python ${./metadata.py} ${locker}/bin/standalone-clojure-nix-locker
    touch $out
  '';
  # nix-prefetch-git adds the worktree to the Nix store, which the sandbox has no access to.
  gitlibs = pkgs.runCommand "locker-gitlibs-tests" {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.git
      pkgs.babashka
      (pkgs.writeShellScriptBin "nix-prefetch-git" ''echo '{"sha256": "unused"}' '')
    ];
  } ''
    python ${./gitlibs.py} ${locker}/bin/standalone-clojure-nix-locker
    touch $out
  '';
  environment = pkgs.runCommand "locker-environment-tests" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python ${./environment.py} \
      ${(utils.wrapPrograms fixtureHome "locked-bash" [ "${pkgs.bash}/bin/bash" ])}/bin/bash \
      ${utils.shellEnv fixtureHome} \
      ${(utils.wrapPrograms (home { maven = {}; git = {}; }) "other-locked-bash" [ "${pkgs.bash}/bin/bash" ])}/bin/bash
    touch $out
  '';
  prep = pkgs.runCommand "locker-prep-tests" {} ''
    output=$(${pkgs.jdk}/bin/java -cp ${prepHome}/.gitlibs/libs/test/prep-fixture/${prepFixtureRev}/target/classes Fixture)
    test "$output" = prepped
    touch $out
  '';
  tags = pkgs.runCommand "locker-tags-tests" {
    nativeBuildInputs = [ (utils.wrapClojure tagHome pkgs.clojure) pkgs.git ];
  } ''
    coord='{:git/url "https://example.invalid/tagged.git" :git/tag "v1" :git/sha "5bd074a"}'
    output=$(clojure -Srepro -Sdeps "{:deps {org.clojure/clojure {:mvn/version \"1.12.0\"} test/tagged $coord}}" -M -e "(require 'tagged) (print tagged/answer)")
    test "$output" = :tagged
    touch $out
  '';
  fsck-rejected-commit = pkgs.runCommand "locker-fsck-rejected-commit-tests" { nativeBuildInputs = [ pkgs.git ]; } ''
    repo=${repoCache { "test/tagged/${badTimezoneEntry.rev}" = badTimezoneEntry; }}/${badTimezoneEntry.common_dir}
    test "$(git --git-dir="$repo" rev-parse 'v1^{commit}')" = ${badTimezoneEntry.rev}
    touch $out
  '';
  # The first entry writes the commit that rev names, so only a check of each entry catches the second.
  tampered-commit = pkgs.testers.testBuildFailure' {
    drv = repoCache {
      "test/tagged/${tagFixtureRev}" = tagEntry;
      "test/tampered/${tagFixtureRev}" = tagEntry // { inherit (badTimezoneEntry) commit_object; };
    };
    expectedBuilderLogEntries = [ "test/tampered/${tagFixtureRev}" ];
  };
  resolver = resolverCheck pkgs.clojure "success";
  resolver-new = resolverCheck newerClojure "failure";
}
