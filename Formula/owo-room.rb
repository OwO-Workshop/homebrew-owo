class OwoRoom < Formula
  desc "Apple Silicon zero-cloud P2P WebRTC room daemon (owo-roomd)"
  homepage "https://github.com/OwO-Workshop/owo-room"
  url "https://github.com/OwO-Workshop/owo-room/releases/download/v0.1.0/owo-room-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "922beab63d1767d9605bbdf2f9b854f9ebebf6efc3a87b7eb9c321687f9e3550"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install(File.exist?("libexec/owo-roomd") ? "libexec/owo-roomd" : "owo-roomd")
    (pkgshare/"launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl").write <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>dev.constdecimalserrno.owo-roomd</string>
        <key>ProgramArguments</key>
        <array>
          <string>#{opt_libexec}/owo-roomd</string>
          <string>--launchd</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoRoomControlSocket</key>
          <dict>
            <key>SockFamily</key>
            <string>Unix</string>
            <key>SockType</key>
            <string>Stream</string>
            <key>SockPathName</key>
            <string>__OWO_RUNTIME_DIR__/room/control.sock</string>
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
        <string>__OWO_LOG_DIR__/owo-roomd.out.log</string>
        <key>StandardErrorPath</key>
        <string>__OWO_LOG_DIR__/owo-roomd.err.log</string>
      </dict>
      </plist>
    XML

    if File.exist?("share/owo/components/room.json")
      (share/"owo/components").install "share/owo/components/room.json"
    else
      (share/"owo/components/room.json").write <<~JSON
        {
          "schema_version": 1,
          "service_id": "room",
          "display_name": "OwO Room",
          "binary_path": "#{opt_libexec}/owo-roomd",
          "direct_socket": "~/Library/Application Support/owo/room/control.sock",
          "config_file": "room.toml",
          "config_schema_path": "#{opt_share}/owo/schemas/room.schema.json",
          "ui_surface": {
            "surface": "room",
            "title": "Room",
            "description": "Direct P2P voice, video, screen-share & terminal co-working",
            "bundle_dir": "#{opt_share}/owo/ui/room",
            "icon": "owo-room"
          },
          "default_policy_tier": "read-only",
          "purge_metadata": {
            "runtime_dir": "room",
            "bundle_id": "dev.constdecimalserrno.owo-room",
            "keychain_service": "dev.constdecimalserrno.owo-room",
            "tcc_reset": false
          },
          "cold_start": {
            "kind": "launchd",
            "label": "dev.constdecimalserrno.owo-roomd"
          }
        }
      JSON
    end

    if File.exist?("share/owo/schemas/room.schema.json")
      (share/"owo/schemas").install "share/owo/schemas/room.schema.json"
    else
      (share/"owo/schemas/room.schema.json").write <<~JSON
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/room.schema.json",
          "title": "OwO Room Configuration (room.toml)",
          "type": "object"
        }
      JSON
    end

    (share/"owo/ui").install "share/owo/ui/room" if File.directory?("share/owo/ui/room")
  end

  def caveats
    <<~EOS
      `owo-room` runs with zero forced sibling installs, zero idle ports, zero
      cloud relays (user-initiated direct P2P only), and never modifies
      ~/.claude, ~/.codex, ~/.gemini, or your shell rc files automatically.

      `owo-roomd` is installed off PATH at #{opt_libexec}/owo-roomd.
      Its socket-activated launchd plist template (0% idle CPU/RAM,
      SockPathMode=384) is staged at:
        #{opt_pkgshare}/launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl

      To opt in to launchd socket activation (never enabled silently on install):
        owo daemon install room

      Config lives in ~/.config/owo/room.toml (0600).
      Invoke OwO Room through the unified `owo` CLI, WebView, or MCP bridge:
        owo room --help
        owo ui room
        owo mcp --service room
    EOS
  end

  test do
    assert_path_exists libexec/"owo-roomd"
    assert_predicate libexec/"owo-roomd", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-roomd")
    assert_match version.to_s, shell_output("#{libexec}/owo-roomd --version")
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-roomd.plist.tmpl"

    assert_path_exists share/"owo/components/room.json"
    assert_path_exists share/"owo/schemas/room.schema.json"
    assert_path_exists share/"owo/ui/room/index.html"
    manifest = JSON.parse((share/"owo/components/room.json").read)
    assert_equal 1, manifest["schema_version"]
    assert_equal "room", manifest["service_id"]
    schema = JSON.parse((share/"owo/schemas/room.schema.json").read)
    assert_equal "object", schema["type"]
  end
end
