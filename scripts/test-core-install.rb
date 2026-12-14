# frozen_string_literal: true

# Exercise the actual formula against an offline archive fixture without a Homebrew prefix.
require "fileutils"
require "tmpdir"

class Formula
  %i[desc homepage url sha256 license depends_on test].each do |key|
    define_singleton_method(key) { |*_args| nil }
  end

  class Destination
    def initialize(path)
      @path = path
      FileUtils.mkdir_p(path)
    end

    def install(*files)
      FileUtils.cp(files, @path, preserve: true)
    end
  end

  def bin
    Destination.new("installed/bin")
  end

  def libexec
    Destination.new("installed/libexec")
  end
end

require_relative "../Formula/owo-core"

Dir.mktmpdir do |tmp|
  Dir.chdir(tmp) do
    FileUtils.mkdir_p(%w[bin libexec])
    %w[bin/owo bin/owod libexec/owo-ptyd libexec/owo-authd libexec/owo-auth-probe
       libexec/owo-hw-broker libexec/owo-stats libexec/owo-ssh-bridge].each do |path|
      File.write(path, File.basename(path))
      File.chmod(0o755, path)
    end

    OwoCore.new.install
    %w[owo-authd owo-auth-probe].each do |name|
      path = File.join("installed", "libexec", name)
      raise "Missing executable sibling #{path}" unless File.executable?(path) && File.read(path) == name
    end
  end
end
