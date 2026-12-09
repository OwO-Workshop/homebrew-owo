class OwoPrint < Formula
  desc "Apple Silicon LAN-only 3D printer daemon (owo-printd)"
  homepage "https://github.com/OwO-Workshop/owo-print"
  url "https://github.com/OwO-Workshop/owo-print/releases/download/v0.1.0/owo-print-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "c7cf7650c4733e6eb6fd9a5ce5a3c73660888fe5adbdef2446136b0830be9c14"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install(File.exist?("libexec/owo-printd") ? "libexec/owo-printd" : "owo-printd")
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
          <key>OwoPrintControlSocket</key>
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

    if File.exist?("share/owo/components/print.json")
      (share/"owo/components").install "share/owo/components/print.json"
    else
      (share/"owo/components/print.json").write <<~JSON
        {
          "schema_version": 1,
          "service_id": "print",
          "display_name": "OwO Print",
          "binary_path": "#{opt_libexec}/owo-printd",
          "direct_socket": "~/Library/Application Support/owo/print/control.sock",
          "config_file": "print.toml",
          "config_schema_path": "#{opt_share}/owo/schemas/print.schema.json",
          "default_policy_tier": "off",
          "purge_metadata": {
            "runtime_dir": "print",
            "keychain_service": "dev.constdecimalserrno.owo-print"
          },
          "cold_start": {
            "kind": "launchd",
            "label": "dev.constdecimalserrno.owo-printd"
          }
        }
      JSON
    end

    if File.exist?("share/owo/schemas/print.schema.json")
      (share/"owo/schemas").install "share/owo/schemas/print.schema.json"
    else
      (share/"owo/schemas/print.schema.json").write <<~JSON
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/print.schema.json",
          "title": "OwO Print Configuration (print.toml)",
          "type": "object"
        }
      JSON
    end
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

      Printer profiles live in ~/.config/owo/print.toml; printer access codes
      live only in the macOS Keychain, never in that file.
      Invoke OwO Print through the unified `owo` CLI or WebView:
        owo print --help
        owo mcp --service print
        owo ui print
    EOS
  end

  test do
    assert_path_exists libexec/"owo-printd"
    assert_predicate libexec/"owo-printd", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-printd")
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-printd.plist.tmpl"

    assert_path_exists share/"owo/components/print.json"
    assert_path_exists share/"owo/schemas/print.schema.json"
    manifest = JSON.parse((share/"owo/components/print.json").read)
    assert_equal 1, manifest["schema_version"]
    assert_equal "print", manifest["service_id"]
    schema = JSON.parse((share/"owo/schemas/print.schema.json").read)
    assert_equal "object", schema["type"]
  end
end
