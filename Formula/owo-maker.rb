class OwoMaker < Formula
  desc "Apple Silicon local-only CAD, ECAD, Blender, and offline DFM daemon"
  homepage "https://github.com/OwO-Workshop/owo-maker"
  url "https://github.com/OwO-Workshop/owo-maker/releases/download/v0.1.0/owo-maker-0.1.0-aarch64-apple-darwin.tar.gz"
  sha256 "a162f476fc6cadb24d3f794c41fc96d12dc85ae68d9422ad9127bc3478ebbfe3"
  license "Apache-2.0"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install(File.exist?("libexec/owo-maker") ? "libexec/owo-maker" : "owo-maker")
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
          <string>--idle-timeout-secs</string>
          <string>120</string>
        </array>
        <key>Sockets</key>
        <dict>
          <key>OwoMakerControlSocket</key>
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

    if File.exist?("share/owo/components/maker.json")
      (share/"owo/components").install "share/owo/components/maker.json"
    else
      (share/"owo/components/maker.json").write <<~JSON
        {
          "schema_version": 1,
          "service_id": "maker",
          "display_name": "OwO Maker",
          "binary_path": "#{opt_libexec}/owo-maker",
          "direct_socket": "~/Library/Application Support/owo/maker/control.sock",
          "config_file": "maker.toml",
          "config_schema_path": "#{opt_share}/owo/schemas/maker.schema.json",
          "default_policy_tier": "off",
          "purge_metadata": {
            "runtime_dir": "maker"
          },
          "cold_start": {
            "kind": "launchd",
            "label": "dev.constdecimalserrno.owo-maker"
          }
        }
      JSON
    end

    if File.exist?("share/owo/schemas/maker.schema.json")
      (share/"owo/schemas").install "share/owo/schemas/maker.schema.json"
    else
      (share/"owo/schemas/maker.schema.json").write <<~JSON
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "$id": "https://owo-workshop.github.io/owo-spec/schemas/v1/maker.schema.json",
          "title": "OwO Maker Configuration (maker.toml)",
          "type": "object"
        }
      JSON
    end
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

      Config lives in ~/.config/owo/maker.toml (0600).
      Invoke OwO Maker through the unified `owo` CLI, MCP bridge, or WebView:
        owo maker doctor
        owo mcp --service maker
        owo ui maker
    EOS
  end

  test do
    assert_path_exists libexec/"owo-maker"
    assert_predicate libexec/"owo-maker", :executable?
    assert_match "arm64", shell_output("file #{libexec}/owo-maker")
    assert_match version.to_s, shell_output("#{libexec}/owo-maker --version")
    assert_match "serve", shell_output("#{libexec}/owo-maker --help")
    assert_path_exists pkgshare/"launchd/dev.constdecimalserrno.owo-maker.plist.tmpl"

    assert_path_exists share/"owo/components/maker.json"
    assert_path_exists share/"owo/schemas/maker.schema.json"
    manifest = JSON.parse((share/"owo/components/maker.json").read)
    assert_equal 1, manifest["schema_version"]
    assert_equal "maker", manifest["service_id"]
    schema = JSON.parse((share/"owo/schemas/maker.schema.json").read)
    assert_equal "object", schema["type"]
  end
end
