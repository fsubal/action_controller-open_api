require "digest"
require "json"
require "net/http"
require "rubygems/package"
require "stringio"
require "time"
require "zlib"

# Behind `rake redoc:update`. The gem has only the URL and the hash of Redoc, which Dependabot can't update.
module RedocUpdate
  REGISTRY_URL = "https://registry.npmjs.org/redoc".freeze
  BUNDLE = "bundles/redoc.standalone.js".freeze
  SOURCE = "lib/action_controller/open_api.rb".freeze
  DOCUMENTS = %w[README.md ARCHITECTURE.md skills/action-controller-open-api/SKILL.md].freeze

  # A compromised release is often found within days. Dependabot waits as long (`cooldown`).
  COOLDOWN = 7 * 24 * 60 * 60

  module_function

  def current_version(root)
    File.read(File.join(root, SOURCE))[%r{/redoc@(\d+\.\d+\.\d+)/}, 1] or raise "No version of Redoc in #{SOURCE}"
  end

  # Stays on the major version, as the pages are written for it, and never goes back.
  def newest_version(metadata, current, now: Time.now)
    current = Gem::Version.new(current)

    releases = metadata.fetch("versions").reject { |_, package| package["deprecated"] }.keys.grep(/\A\d+\.\d+\.\d+\z/)
    old_enough = releases.select { |version| Time.iso8601(metadata.fetch("time").fetch(version)) <= now - COOLDOWN }
    candidates = old_enough.map { |version| Gem::Version.new(version) }
    newer = candidates.select { |version| version > current && version.segments.first == current.segments.first }

    (newer.max || current).to_s
  end

  def fetch_metadata
    JSON.parse(get(REGISTRY_URL))
  end

  # The hash of the file in the npm package, which the CDN must serve unchanged.
  def fetch_integrity(version)
    dist = JSON.parse(get("#{REGISTRY_URL}/#{version}")).fetch("dist")
    tarball = get(dist.fetch("tarball"))
    raise "The npm package of Redoc #{version} doesn't match its hash" unless dist.fetch("integrity").split.include?(integrity(tarball, 512))

    hash = integrity(read_bundle(tarball), 384)
    raise "jsDelivr's Redoc #{version} isn't that of the npm package" unless integrity(get(cdn_url(version)), 384) == hash

    hash
  end

  def write(root, from:, to:, integrity:)
    edit(root, SOURCE) do |text|
      text.sub(cdn_url(from), cdn_url(to)).sub(/(REDOC_JS_INTEGRITY = ")[^"]+/) { "#{Regexp.last_match(1)}#{integrity}" }
    end
    DOCUMENTS.each { |path| edit(root, path) { |text| replace_version(text, from, to) } }
    edit(root, "CHANGELOG.md") { |text| add_to_changelog(text, to) }
  end

  # Only on lines about Redoc, as another project may have the same version.
  def replace_version(text, from, to)
    text.gsub(/^.*redoc.*$/i) { |line| line.gsub(/(?<![\d.])#{Regexp.escape(from)}(?!\.?\d)/, to) }
  end

  # One entry for each release of the gem, however often Redoc is updated before it.
  def add_to_changelog(text, version)
    entry = "- The document page and `precompile`'s HTML load Redoc #{version} by default"
    earlier = /^- The document page and `precompile`'s HTML load Redoc \S+ by default$/

    text.sub(/^## \[Unreleased\]\n.*?(?=^## \[|\z)/m) do |section|
      if section.match?(earlier)
        section.sub(earlier, entry)
      elsif section.include?("### Changed\n")
        section.sub("### Changed\n", "### Changed\n#{entry}\n")
      else
        "#{section.rstrip}\n\n### Changed\n#{entry}\n\n"
      end
    end
  end

  def cdn_url(version)
    "https://cdn.jsdelivr.net/npm/redoc@#{version}/#{BUNDLE}"
  end

  def integrity(content, bits)
    "sha#{bits}-#{Digest::SHA2.new(bits).base64digest(content)}"
  end

  def read_bundle(tarball)
    Zlib::GzipReader.wrap(StringIO.new(tarball)) do |gzip|
      Gem::Package::TarReader.new(gzip) do |tar|
        tar.each { |file| return file.read if file.full_name == "package/#{BUNDLE}" }
      end
    end
    raise "The npm package of Redoc has no #{BUNDLE}"
  end

  def get(url)
    response = Net::HTTP.get_response(URI(url))
    raise "#{url} responded with #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body
  end

  def edit(root, path)
    file = File.join(root, path)
    File.write(file, yield(File.read(file, encoding: "UTF-8")))
  end
end
