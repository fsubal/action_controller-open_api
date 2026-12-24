require "spec_helper"
require "fileutils"
require "tmpdir"
require_relative "../../rakelib/redoc_update"

RSpec.describe RedocUpdate do
  let(:root) { File.expand_path("../..", __dir__) }

  describe ".newest_version" do
    let(:now) { Time.utc(2026, 12, 24) }

    def newest(current, releases, deprecated: [])
      metadata = {
        "versions" => releases.to_h { |version, _| [version, deprecated.include?(version) ? { "deprecated" => "Broken" } : {}] },
        "time" => releases
      }
      described_class.newest_version(metadata, current, now: now)
    end

    it "compares versions by number" do
      expect(newest("3.4.2", { "3.9.0" => "2026-11-01T00:00:00.000Z", "3.10.0" => "2026-11-02T00:00:00.000Z" })).to eq "3.10.0"
    end

    it "waits until a release is 7 days old" do
      expect(newest("3.4.2", { "3.5.0" => "2026-12-17T00:00:00.000Z", "3.5.1" => "2026-12-17T00:00:01.000Z" })).to eq "3.5.0"
    end

    it "ignores other major versions, prereleases and deprecated releases" do
      releases = %w[2.9.0 3.5.0 3.6.0-rc.1 4.0.0].to_h { |version| [version, "2026-11-01T00:00:00.000Z"] }
      expect(newest("3.4.2", releases, deprecated: ["3.5.0"])).to eq "3.4.2"
    end

    it "never goes back, where the current version is newer than 7 days" do
      expect(newest("3.4.2", { "3.4.1" => "2026-12-01T00:00:00.000Z", "3.4.2" => "2026-12-21T00:00:00.000Z" })).to eq "3.4.2"
    end
  end

  describe ".write" do
    # On copies of the real files, so that a change to them can't break the task unnoticed.
    it "updates the URL, the hash and every document" do
      Dir.mktmpdir do |dir|
        paths = [described_class::SOURCE, *described_class::DOCUMENTS, "CHANGELOG.md"]
        paths.each do |path|
          FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
          FileUtils.cp(File.join(root, path), File.join(dir, path))
        end
        from = described_class.current_version(dir)

        described_class.write(dir, from: from, to: "3.99.0", integrity: "sha384-new")

        expect(described_class.current_version(dir)).to eq "3.99.0"
        expect(File.read(File.join(dir, described_class::SOURCE))).to include('REDOC_JS_INTEGRITY = "sha384-new"')
        expect(described_class::DOCUMENTS.map { |path| File.read(File.join(dir, path)) })
          .to all(include("3.99.0").and(satisfy { |text| text.lines.grep(/redoc/i).none? { |line| line.include?(from) } }))
        expect(File.read(File.join(dir, "CHANGELOG.md"))).to include("load Redoc 3.99.0 by default")
      end
    end
  end

  describe ".add_to_changelog" do
    let(:released) { "## [0.1.0] - 2026-12-24\n\n### Changed\n- Something\n" }

    def entry(version)
      "- The document page and `precompile`'s HTML load Redoc #{version} by default\n"
    end

    it "adds a section to an empty one" do
      expect(described_class.add_to_changelog("## [Unreleased]\n\n#{released}", "3.5.0"))
        .to eq "## [Unreleased]\n\n### Changed\n#{entry('3.5.0')}\n#{released}"
    end

    it "adds to a section that exists" do
      expect(described_class.add_to_changelog("## [Unreleased]\n\n### Changed\n- Other\n\n#{released}", "3.5.0"))
        .to eq "## [Unreleased]\n\n### Changed\n#{entry('3.5.0')}- Other\n\n#{released}"
    end

    it "replaces an unreleased entry, and leaves a released one" do
      expect(described_class.add_to_changelog("## [Unreleased]\n\n### Changed\n#{entry('3.5.0')}\n#{released}#{entry('3.4.2')}", "3.6.0"))
        .to eq "## [Unreleased]\n\n### Changed\n#{entry('3.6.0')}\n#{released}#{entry('3.4.2')}"
    end
  end

  describe ".replace_version" do
    it "leaves longer versions and lines about other projects" do
      text = "redoc@3.4.2 redoc-3.4.2.tgz Redoc 3.4.21 and 13.4.2\nRuby 3.4.2\n"
      expect(described_class.replace_version(text, "3.4.2", "3.5.0"))
        .to eq "redoc@3.5.0 redoc-3.5.0.tgz Redoc 3.4.21 and 13.4.2\nRuby 3.4.2\n"
    end
  end
end
