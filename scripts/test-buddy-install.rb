# frozen_string_literal: true

# Exercise Formula/owo-buddy.rb against an offline archive fixture without a Homebrew prefix.
require "fileutils"
require "pathname"
require "tmpdir"

class Formula
  %i[desc homepage url sha256 license depends_on test].each do |key|
    define_singleton_method(key) { |*_args| nil }
  end

  class Destination
    def initialize(path)
      @path = Pathname.new(path)
      FileUtils.mkdir_p(@path)
    end

    def /(other)
      Destination.new(@path.join(other))
    end

    def install(*files)
      files.flatten.each do |file|
        FileUtils.cp_r(file, @path, preserve: true)
      end
    end
  end

  def libexec
    Destination.new("installed/libexec")
  end

  def pkgshare
    Destination.new("installed/share/owo-buddy")
  end

  def opt_pkgshare
    Pathname.new("installed/share/owo-buddy")
  end
end

require_relative "../Formula/owo-buddy"

SHIPPED_BIOMES = %w[
  ancient-temple
  christmas
  cozy-studio
  cyber-arcade
  deep-ocean
  enchanted-forest
  fourth-of-july
  halloween
  sakura-shrine
  space
].freeze

Dir.mktmpdir do |tmp|
  Dir.chdir(tmp) do
    FileUtils.mkdir_p(%w[libexec share/owo-buddy/components share/owo-buddy/buddies/neko])
    File.write("libexec/owo-buddyd", "owo-buddyd")
    File.chmod(0o755, "libexec/owo-buddyd")
    File.write("share/owo-buddy/components/owo-buddy.json", '{"schema_version":2,"service_id":"buddy"}')
    File.write("share/owo-buddy/buddies/neko/buddy.json", '{"id":"neko"}')

    SHIPPED_BIOMES.each do |biome|
      dir = File.join("share/owo-buddy/packs/biomes", biome)
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "biome.json"), %({"id":"#{biome}"}))
    end

    formula = OwoBuddy.new
    formula.install

    buddyd = File.join("installed", "libexec", "owo-buddyd")
    raise "Missing executable #{buddyd}" unless File.executable?(buddyd) && File.read(buddyd) == "owo-buddyd"

    manifest = File.join("installed", "share", "owo-buddy", "components", "owo-buddy.json")
    raise "Missing manifest #{manifest}" unless File.file?(manifest)

    buddy_pack = File.join("installed", "share", "owo-buddy", "buddies", "neko", "buddy.json")
    raise "Missing buddy pack #{buddy_pack}" unless File.file?(buddy_pack)

    SHIPPED_BIOMES.each do |biome|
      biome_json = File.join("installed", "share", "owo-buddy", "packs", "biomes", biome, "biome.json")
      raise "Missing shipped biome pack #{biome_json}" unless File.file?(biome_json)
    end

    caveats = formula.caveats
    raise "Caveats must direct users to owo activate --from-homebrew" unless caveats.include?("owo activate --from-homebrew")
    raise "Caveats must direct users to owo doctor --fix" unless caveats.include?("owo doctor --fix")
    raise "Caveats must document the owo-buddy cask" unless caveats.include?("brew install --cask owo-workshop/owo/owo-buddy")
    if caveats.include?("~/.owo/global/components/owo-buddy.json") || caveats.include?("install -m 0600")
      raise "Caveats must not instruct manual copying of owo-buddy.json into ~/.owo/global/components/"
    end
  end
end
