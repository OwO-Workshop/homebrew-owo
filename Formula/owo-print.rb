class OwoPrint < Formula
  desc "Apple Silicon LAN-only 3D printer CLI, owo-printd daemon, and MCP bridge"
  homepage "https://github.com/OwO-Workshop/owo-print"
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "c7cf7650c4733e6eb6fd9a5ce5a3c73660888fe5adbdef2446136b0830be9c14"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "owo-printd"
    (pkgshare/"launchd/dev.constdecimalserrno.owo-printd.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-printd</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-printd</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoPrintSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/print/control.sock</string>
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
        <string>__OWO_LOG_DIR__/owo-printd.out.log</string>
        <key>StandardErrorPath</key>
        <string>__OWO_LOG_DIR__/owo-printd.err.log</string>
      </dict>
      </plist>
    XML
  end

  def caveats
    <<~EOS
      `owo-print` runs with zero forced sibling installs, zero cloud or
      internet connections (printer traffic stays strictly within your pinned
      LAN-only RFC 1918 boundary), and never modifies ~/.claude, ~/.codex,
      ~/.gemini, or your shell rc files automatically.

      `owo-printd` is installed off PATH at #{opt_libexec}/owo-printd.
      Its socket-activated launchd plist template (0% idle CPU/RAM,
      SockPathMode=384) is staged at:
        #{opt_pkgshare}/launchd/dev.constdecimalserrno.owo-printd.plist.tmpl

      To opt in to launchd socket activation (never enabled silently on install):
        owo daemon install print
        brew services start owo-print

      Printer profiles live in ~/.config/owo/print.toml; printer access codes
      live only in the macOS Keychain, never in that file.
      Invoke OwO Print through the unified `owo` CLI or WebView:
        owo print --help
        owo mcp --service print
        owo ui print
    EOS
  end

  service do
    run [opt_libexec/"owo-printd", "--launchd"]
    name macos: "dev.constdecimalserrno.owo-printd"
    keep_alive false
    run_at_load false
    process_type :standard
    throttle_interval 1
    stop_timeout 5
  end

  test do
    assert_path_exists libexec/"owo-printd"
    assert_predicate libexec/"owo-printd", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-printd")
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-printd.plist.tmpl"
  end
end
