class OwoMaker < Formula
  desc "Apple Silicon local-only CAD, ECAD, Blender, and offline DFM CLI"
  homepage "https://github.com/OwO-Workshop/owo-maker"
  url "https://github.com/OwO-Workshop/owo-maker/releases/download/v0.1.0/owo-maker-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "a162f476fc6cadb24d3f794c41fc96d12dc85ae68d9422ad9127bc3478ebbfe3"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-maker"
    (pkgshare/"launchd/dev.constdecimalserrno.owo-maker.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-maker</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-maker</string>
          <string>serve</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoMakerSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/maker/control.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
        </dict>
        <key>RunAtLoad</key>
        <false/>
        <key>KeepAlive</key>
        <false/>
        <key>ProcessType</key>
        <string>Standard</string>
        <key>ExitTimeOut</key>
        <integer>5</integer>
        <key>ThrottleInterval</key>
        <integer>1</integer>
        <key>StandardOutPath</key>
        <string>__OWO_LOG_DIR__/owo-maker.out.log</string>
        <key>StandardErrorPath</key>
        <string>__OWO_LOG_DIR__/owo-maker.err.log</string>
      </dict>
      </plist>
    XML
  end

  def caveats
    <<~EOS
      `owo-maker` runs with zero forced sibling installs, zero cloud or
      internet connections (100% local FOSS CAD/ECAD/Blender/DFM per ADR-0014),
      and never modifies ~/.claude, ~/.codex, ~/.gemini, or your shell rc files
      automatically.

      `owo-maker` is installed off PATH at #{opt_libexec}/owo-maker.
      Its socket-activated launchd plist template (0% idle CPU/RAM,
      SockPathMode=384) is staged at:
        #{opt_pkgshare}/launchd/dev.constdecimalserrno.owo-maker.plist.tmpl

      To opt in to launchd socket activation (never enabled silently on install):
        owo daemon install maker
        brew services start owo-maker

      Config lives in ~/.config/owo/maker.toml (0600).
      Invoke OwO Maker through the unified `owo` CLI, MCP bridge, or WebView:
        owo maker doctor
        owo mcp --service maker
        owo ui maker
    EOS
  end

  service do
    run [opt_libexec/"owo-maker", "serve", "--launchd"]
    name macos: "dev.constdecimalserrno.owo-maker"
    keep_alive false
    run_at_load false
    process_type :standard
    throttle_interval 1
    stop_timeout 5
  end

  test do
    assert_path_exists libexec/"owo-maker"
    assert_predicate libexec/"owo-maker", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-maker")
    assert_match version.to_s, shell_output("#{libexec}/owo-maker --version")
    assert_match "doctor", shell_output("#{libexec}/owo-maker --help")
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-maker.plist.tmpl"
  end
end
