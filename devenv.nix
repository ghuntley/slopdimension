{ pkgs, lib, config, inputs, ... }:

{
  # https://devenv.sh/basics/
  env.GREET = "devenv";

  # https://devenv.sh/packages/
  packages = [
    pkgs.ffmpeg
    pkgs.espeak-ng
    pkgs.inotify-tools
    pkgs.mediamtx
    pkgs.git
    pkgs.nodejs
    pkgs.uv
    pkgs.playwright-test
    pkgs.playwright-driver
  ];

  env.PLAYWRIGHT_BROWSERS_PATH = pkgs.playwright-driver.browsers;
  env.PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "true";

  # https://devenv.sh/languages/
  languages.rust.enable = true;
  languages.elixir.enable = true;
  languages.python.enable = true;

  # https://devenv.sh/processes/
  # processes.dev.exec = "${lib.getExe pkgs.watchexec} -n -- ls -la";
  processes.mediamtx.exec = "${lib.getExe pkgs.mediamtx} mediamtx.yml";

  # https://devenv.sh/services/
  services.postgres = {
    enable = true;
    initialDatabases = [{ name = "slop_dimension_dev"; }];
  };

  # https://devenv.sh/scripts/
  scripts.dev.exec = ''
    set -eu
    mkdir -p var/media
    export MEDIA_ENABLED=true
    export MEDIA_ENCODER_ENABLED=true
    export MEDIA_COORDINATOR_ENABLED=true
    uv sync --frozen
    devenv up -d
    mix ecto.migrate
    exec mix phx.server "$@"
  '';

  scripts.hello.exec = ''
    echo hello from $GREET
  '';

  # https://devenv.sh/basics/
  enterShell = ''
    hello         # Run scripts directly
    git --version # Use packages
  '';

  # https://devenv.sh/tasks/
  # tasks = {
  #   "myproj:setup".exec = "mytool build";
  #   "devenv:enterShell".after = [ "myproj:setup" ];
  # };

  # https://devenv.sh/tests/
  enterTest = ''
    echo "Running tests"
    git --version | grep --color=auto "${pkgs.git.version}"
  '';

  # https://devenv.sh/git-hooks/
  # git-hooks.hooks.shellcheck.enable = true;

  # See full reference at https://devenv.sh/reference/options/
}
