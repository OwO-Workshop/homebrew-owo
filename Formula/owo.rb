class Owo < Formula
  desc "Apple Silicon CLI, owo ui server, owo mcp, owo-fetch, and owo-hw-broker"
  homepage "https://github.com/OwO-Workshop/owo-control"
  url "https://github.com/OwO-Workshop/owo-control/releases/download/v0.1.0/owo-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "01a0e32eb68e51197e91a48a72f9474c99492543586e7338657b318b53b7141d"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos

  def install
    bin.install "owo"
    libexec.install "owo-hw-broker", "owo-fetch"
    libexec.install "owod" if File.exist?("owod")
    (pkgshare/"launchd/dev.constdecimalserrno.owod.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owod</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owod</string>
          <string>--launchd</string>
          <string>--idle-timeout-secs</string>
          <string>120</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoCtlSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/owod.sock</string>
            <key>SockPathMode</key>
            <integer>384</integer>
          </dict>
          <key>OwoUiSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/ui.sock</string>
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
        <string>__OWO_LOG_DIR__/owod.out.log</string>
        <key>StandardErrorPath</key>
        <string>__OWO_LOG_DIR__/owod.err.log</string>
      </dict>
      </plist>
    XML
    (pkgshare/"launchd/dev.constdecimalserrno.owo-hw-broker.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-hw-broker</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-hw-broker</string>
          <string>--launchd</string>
          <string>--idle-timeout-secs</string>
          <string>300</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoHwBrokerSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/hardware/broker.sock</string>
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
        <string>__OWO_LOG_DIR__/hw-broker.out.log</string>
        <key>StandardErrorPath</key>
        <string>__OWO_LOG_DIR__/hw-broker.err.log</string>
      </dict>
      </plist>
    XML
  end

  def caveats
    <<~EOS
      `owo` is the single user-facing CLI on PATH (`bin/owo`). Internal daemons
      and helpers (`owo-hw-broker`, `owo-fetch`, and `owod` when bundled) live
      off PATH in #{opt_libexec} with zero forced transitive dependencies, zero
      host network connections, and never modify ~/.claude, ~/.codex, ~/.gemini,
      or your shell rc files automatically.

      `owod` is strictly optional (Pillar 1 Standalone-First): every OwO product
      works standalone without `owod`. Canonical socket-activated launchd plist
      templates (0% idle CPU/RAM, SockPathMode=384) are staged under:
        #{opt_pkgshare}/launchd/

      To opt in to launchd socket activation (never enabled silently on install):
        owo daemon install
        brew services start owo

      Inspect installed OwO components, open the local WebView UI, or inspect MCP:
        owo status
        owo ui
        owo mcp print --agent all
    EOS
  end

  service do
    run [opt_libexec/"owod", "--launchd", "--idle-timeout-secs", "120"]
    name macos: "dev.constdecimalserrno.owod"
    keep_alive false
    run_at_load false
    process_type :standard
    throttle_interval 1
    stop_timeout 5
  end

  test do
    assert_path_exists bin/"owo"
    assert_predicate bin/"owo", :executable?
    assert_match "arm64", shell_output("file #{bin}/owo")
    assert_match version.to_s, shell_output("#{bin}/owo --version")
    assert_match "owo status", shell_output("#{bin}/owo --help")
    assert_match "serve-socket", shell_output("#{bin}/owo ui --help")

    %w[owo-hw-broker owo-fetch].each do |helper|
      assert_path_exists libexec/helper
      assert_predicate libexec/helper, :executable?
      assert_match "arm64", shell_output("file #{libexec}/#{helper}")
      assert_match version.to_s, shell_output("#{libexec}/#{helper} --version")
      assert_match helper, shell_output("#{libexec}/#{helper} --help")
    end

    if (libexec/"owod").exist?
      assert_predicate libexec/"owod", :executable?
      assert_match "arm64", shell_output("file #{libexec}/owod")
      assert_match version.to_s, shell_output("#{libexec}/owod --version")
    end

    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owod.plist.tmpl"
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-hw-broker.plist.tmpl"
  end
end
