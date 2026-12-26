require "spec_helper"

RSpec.describe ActionController::OpenApi::Configuration do
  describe "#info" do
    it "defaults to nil" do
      config = described_class.new
      expect(config.info).to be_nil
    end

    it "can be set" do
      config = described_class.new
      config.info = { "title" => "My API", "version" => "1.0" }
      expect(config.info).to eq({ "title" => "My API", "version" => "1.0" })
    end
  end

  describe "#security_schemes" do
    it "defaults to nil" do
      expect(described_class.new.security_schemes).to be_nil
    end
  end

  describe "#redoc_js_source" do
    it "defaults to an exact version" do
      expect(described_class.new.redoc_js_source).to match(%r{/redoc@3\.\d+\.\d+/})
    end

    it "can be set to a custom URL string" do
      config = described_class.new
      config.redoc_js_source = "/assets/redoc.standalone.js"
      expect(config.redoc_js_source).to eq("/assets/redoc.standalone.js")
    end
  end

  describe "#redoc_script_tag" do
    it "lets the browser check the default" do
      expect(described_class.new.redoc_script_tag)
        .to match(%r{\A<script type="module" id="redoc-js" src="https:[^"]+" integrity="sha384-[^"]{64}" crossorigin="anonymous"></script>\z})
    end

    it "has the configured hash with a configured source" do
      config = described_class.new
      config.redoc_js_source = "https://cdn.example.com/redoc.js"
      config.redoc_js_integrity = "sha384-abc"

      expect(config.redoc_script_tag)
        .to eq '<script type="module" id="redoc-js" src="https://cdn.example.com/redoc.js" integrity="sha384-abc" crossorigin="anonymous"></script>'
    end

    it "has the source alone when only that is configured" do
      config = described_class.new
      config.redoc_js_source = '/redoc.js?a=1&b="'

      expect(config.redoc_script_tag).to eq '<script type="module" id="redoc-js" src="/redoc.js?a=1&amp;b=&quot;"></script>'
    end
  end

  describe "#document" do
    let(:config) { described_class.new }

    it "defines a document that takes nothing from the configuration" do
      config.info = { "title" => "Internal" }
      config.security_schemes = { "session" => {} }
      config.document(:public) { |doc| doc.controllers = "/api/public/" }

      document = config.find_document(:public)
      expect(document).to have_attributes(name: "public", controllers: ["api/public"], info: nil, security_schemes: nil)
      expect(config.find_document("public")).to equal document
    end

    it "refuses a document without controllers, a second of the same name and a name that is no directory" do
      error = ActionController::OpenApi::DocumentError
      expect { config.document(:public) }.to raise_error(error, /needs `controllers`/)
      expect { config.document(:public) { |doc| doc.controllers = ["api", "/"] } }.to raise_error(error, /needs `controllers`/)
      expect { config.document("../public") { |doc| doc.controllers = "api" } }.to raise_error(error, /can't name a document/)

      config.document(:public) { |doc| doc.controllers = "api" }
      expect { config.document("public") { |doc| doc.controllers = "api" } }.to raise_error(error, /defined twice/)
    end
  end

  describe "#find_document" do
    let(:config) { described_class.new }

    it "is the one with everything where none is defined" do
      config.info = { "title" => "My API" }

      expect(config.find_document(nil)).to have_attributes(name: nil, controllers: nil, info: { "title" => "My API" })
      expect { config.find_document(:public) }.to raise_error(ActionController::OpenApi::DocumentError, /no document "public"/)
    end

    it "demands a known name where some are defined" do
      config.document(:public) { |doc| doc.controllers = "api/public" }

      expect { config.find_document(nil) }.to raise_error(ActionController::OpenApi::DocumentError, /No document is named.*DOCUMENT=public/)
      expect { config.find_document(:private) }.to raise_error(ActionController::OpenApi::DocumentError, /no document "private"/)
    end
  end
end

RSpec.describe ActionController::OpenApi do
  describe ".configure" do
    after do
      # Reset configuration between tests
      ActionController::OpenApi.instance_variable_set(:@configuration, nil)
    end

    it "yields configuration" do
      ActionController::OpenApi.configure do |config|
        config.info = { "title" => "Test" }
      end

      expect(ActionController::OpenApi.configuration.info).to eq({ "title" => "Test" })
    end
  end

  describe ".configuration" do
    after do
      ActionController::OpenApi.instance_variable_set(:@configuration, nil)
    end

    it "returns a Configuration instance" do
      expect(ActionController::OpenApi.configuration).to be_a ActionController::OpenApi::Configuration
    end

    it "memoizes the configuration" do
      config1 = ActionController::OpenApi.configuration
      config2 = ActionController::OpenApi.configuration
      expect(config1).to equal(config2)
    end
  end
end
