require "json"
require "yaml"
require "pathname"
require "erb"
require "json_schemer"
require "active_support/concern"

require "action_controller/open_api/version"
require "action_controller/open_api/errors"
require "action_controller/open_api/schema_file"
require "action_controller/open_api/schema_file/jsonc"
require "action_controller/open_api/schema_finder"
require "action_controller/open_api/partial_schemas"
require "action_controller/open_api/schema_resolver"
require "action_controller/open_api/route_inspector"
require "action_controller/open_api/route_exporter"
require "action_controller/open_api/media_type"
require "action_controller/open_api/applicable_schemas"
require "action_controller/open_api/parameter_coercion"
require "action_controller/open_api/request_validator"
require "action_controller/open_api/response_validator"
require "action_controller/open_api/action_parameter"
require "action_controller/open_api/controller_methods"
require "action_controller/open_api/definitions"
require "action_controller/open_api/model_annotations"
require "action_controller/open_api/model_check"
require "action_controller/open_api/component_schemas"
require "action_controller/open_api/document"
require "action_controller/open_api/document_builder"
require "action_controller/open_api/static_page"
require "action_controller/open_api/schema_export"
require "action_controller/open_api/railtie" if defined?(Rails::Railtie)

module ActionController
  module OpenApi
    # An exact version, as the pages are written for Redoc 3: version 2 is loaded in
    # another way. `rake redoc:update` changes the URL, the hash and the documents.
    REDOC_JS_URL = "https://cdn.jsdelivr.net/npm/redoc@3.4.2/bundles/redoc.standalone.js".freeze
    REDOC_JS_INTEGRITY = "sha384-1KVnbECiaS0hgly5W5c0WSz8Lhq3/yfC25R+7iZeq6PMvSFVubjVkWUwkvkYGMzZ".freeze

    class Configuration
      attr_accessor :info, :security_schemes, :redoc_js_source
      attr_writer :redoc_js_integrity

      def initialize
        @info = nil
        @security_schemes = nil
        @redoc_js_source = REDOC_JS_URL
        @documents = {}
      end

      # Defines one of several documents, in place of the one with every schema file.
      # It takes nothing from `info` and `security_schemes` of the configuration, which
      # may be about another API.
      def document(name)
        document = Document.new(name)
        raise DocumentError, "The document #{document.name} is defined twice" if @documents.key?(document.name)

        yield document if block_given?
        document.validate!
        @documents[document.name] = document
      end

      def documents
        @documents.values
      end

      # The document of that name, or the one with everything if none is defined. Where
      # some are, a missing name is an error, so that it can't publish a private API.
      def find_document(name)
        return Document.new(nil, info: info, security_schemes: security_schemes) if name.nil? && @documents.empty?

        @documents.fetch(name.to_s) do
          raise DocumentError, "#{name ? "There is no document #{name.to_s.inspect}" : "No document is named"}. #{document_hint}"
        end
      end

      # The hash that the browser checks `redoc_js_source` against. It is known for
      # the default source only; for another, nil means no check.
      def redoc_js_integrity
        @redoc_js_integrity || (REDOC_JS_INTEGRITY if redoc_js_source == REDOC_JS_URL)
      end

      # The `<script>` that loads Redoc, which is an ES module.
      def redoc_script_tag
        src = ERB::Util.html_escape(redoc_js_source)
        return %(<script type="module" id="redoc-js" src="#{src}"></script>) unless redoc_js_integrity

        %(<script type="module" id="redoc-js" src="#{src}" integrity="#{ERB::Util.html_escape(redoc_js_integrity)}" crossorigin="anonymous"></script>)
      end

      private

      def document_hint
        return "`config.document` defines none" if @documents.empty?

        example = @documents.keys.first
        "Name one of #{@documents.keys.join(", ")}, with `defaults: { document: :#{example} }` where the engine is mounted " \
          "or DOCUMENT=#{example} for a rake task"
      end
    end

    class << self
      def configuration
        @configuration ||= Configuration.new
      end

      def configure
        yield(configuration)
      end
    end
  end
end
