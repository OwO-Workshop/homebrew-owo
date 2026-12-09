class OwoStatusline < Formula
  desc "Agent status line: model, context, usage limits and pace"
  homepage "https://github.com/OwO-Workshop/owo-harness"
  url "https://github.com/OwO-Workshop/owo-harness/releases/download/companions-v0.2.0/owo-statusline-0.2.0-aarch64-apple-darwin.tar.gz"
  sha256 "f01d47764896759dbc0b53bb3f8d364a77225af7804410e1d604ca59da1b016c"
  license "MIT"

  depends_on arch: :arm64
  depends_on :macos
  depends_on "owo-workshop/owo/owo"

  def install
    libexec.install "statusline.py"
    chmod 0755, libexec/"statusline.py"
    libexec.install_symlink libexec/"statusline.py" => "owo-statusline"
    doc.install "README.md"
  end

  def caveats
    <<~EOS
      `owo-statusline` is installed off PATH at:
        #{opt_libexec}/owo-statusline

      Wire your coding agent status line hook directly to that path
      (or invoke via `owo harness`).
    EOS
  end

  test do
    payload = '{"model":{"display_name":"TestModel"},"context_window":{"used_percentage":42}}'
    ENV["NO_COLOR"] = "1"
    ENV["OWO_HOME"] = (testpath/"owo").to_s
    output = pipe_output("#{libexec}/owo-statusline", payload)
    assert_match "TestModel", output
    assert_match "ctx 42%", output
  end
end
