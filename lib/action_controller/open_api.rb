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
require "action_controller/open_api/subschemas"
require "action_controller/open_api/common_responses"
require "action_controller/open_api/partial_schemas"
require "action_controller/open_api/schema_resolver"
require "action_controller/open_api/route_inspector"
require "action_controller/open_api/route_exporter"
require "action_controller/open_api/media_type"
require "action_controller/open_api/request_body"
require "action_controller/open_api/applicable_schemas"
require "action_controller/open_api/parameter_coercion"
require "action_controller/open_api/schema_validator"
require "action_controller/open_api/request_validator"
require "action_controller/open_api/response_validator"
require "action_controller/open_api/action_parameter"
require "action_controller/open_api/controller_methods"
require "action_controller/open_api/definitions"
require "action_controller/open_api/component_schemas"
require "action_controller/open_api/document"
require "action_controller/open_api/document_builder"
require "action_controller/open_api/static_page"
require "action_controller/open_api/schema_export"
require "action_controller/open_api/schema_check"
require "action_controller/open_api/schema_check/report"
require "action_controller/open_api/railtie" if defined?(Rails::Railtie)

module ActionController
  # Validates requests and responses against OpenAPI 3.1 operations, which are written in
  # `.schema.json` (or `.jsonc`, `.yaml`, `.yml`) files beside the views, and builds the
  # OpenAPI document from them.
  #
  # Where to look:
  #
  # - {ControllerMethods}: the callbacks and strong parameters that every controller has
  # - {.configure} and {Configuration}: the settings
  # - {Error}: the exceptions, and which of them to rescue
  # - {TestHelper}: the assertion for Minitest and RSpec
  # - {DocumentPage::Engine}: the page with the documentation, to mount in the routes
  #
  # The {file:README.md README} explains how to write schema files, and has the rake tasks.
  module OpenApi
    # The default of {Configuration#redoc_js_source}.
    #
    # An exact version, as the pages are written for Redoc 3: version 2 is loaded in
    # another way. `rake redoc:update` changes the URL, the hash and the documents.
    REDOC_JS_URL = "https://cdn.jsdelivr.net/npm/redoc@3.4.2/bundles/redoc.standalone.js".freeze

    # The hash of {REDOC_JS_URL}, for the browser to check.
    REDOC_JS_INTEGRITY = "sha384-1KVnbECiaS0hgly5W5c0WSz8Lhq3/yfC25R+7iZeq6PMvSFVubjVkWUwkvkYGMzZ".freeze

    # The settings of the gem, which {OpenApi.configure} yields.
    #
    # @example config/initializers/openapi.rb
    #   ActionController::OpenApi.configure do |config|
    #     config.info = { "title" => "My API", "version" => "1.0.0" }
    #     config.security_schemes = {
    #       "bearerAuth" => { "type" => "http", "scheme" => "bearer" }
    #     }
    #   end
    class Configuration
      # The document's [Info Object](https://spec.openapis.org/oas/v3.1.0#info-object).
      # Without one, the document has a placeholder title and version.
      #
      # @return [Hash, nil]
      attr_accessor :info

      # The document's `components/securitySchemes`: by name, the
      # [Security Scheme Objects](https://spec.openapis.org/oas/v3.1.0#security-scheme-object).
      #
      # @return [Hash{String => Hash}, nil]
      attr_accessor :security_schemes

      # The URL that the documentation page loads Redoc from. If you change it, set
      # {#redoc_js_integrity} too, unless you host the file yourself.
      #
      # @return [String] {REDOC_JS_URL} by default
      attr_accessor :redoc_js_source

      attr_writer :redoc_js_integrity

      # @api private
      def initialize
        @info = nil
        @security_schemes = nil
        @redoc_js_source = REDOC_JS_URL
        @documents = {}
      end

      # Defines one of several documents, in place of the one with every schema file.
      # It takes nothing from `info` and `security_schemes` of the configuration, which
      # may be about another API.
      #
      # @example A public and an admin API
      #   ActionController::OpenApi.configure do |config|
      #     config.document :public do |document|
      #       document.controllers = ["api/public"]
      #       document.info = { "title" => "Public API", "version" => "1.0.0" }
      #     end
      #
      #     config.document :admin do |document|
      #       document.controllers = ["api/admin"]
      #     end
      #   end
      #
      # @param name [Symbol, String] letters, digits, `_` and `-`. The engine's mount and the
      #   rake tasks choose the document by it
      # @yieldparam document [Document] the document to set up. It needs {Document#controllers}
      # @return [Document]
      # @raise [DocumentError] if the name is invalid or taken, or no controllers are given
      def document(name)
        document = Document.new(name)
        raise DocumentError, "The document #{document.name} is defined twice" if @documents.key?(document.name)

        yield document if block_given?
        document.validate!
        @documents[document.name] = document
      end

      # The documents that {#document} has defined.
      #
      # @return [Array<Document>]
      def documents
        @documents.values
      end

      # The document of that name, or the one with everything if none is defined. Where
      # some are, a missing name is an error, so that it can't publish a private API.
      #
      # @param name [Symbol, String, nil]
      # @return [Document]
      # @raise [DocumentError] if there is no such document, or the name is missing
      def find_document(name)
        return Document.new(nil, info: info, security_schemes: security_schemes) if name.nil? && @documents.empty?

        @documents.fetch(name.to_s) do
          raise DocumentError, "#{name ? "There is no document #{name.to_s.inspect}" : "No document is named"}. #{document_hint}"
        end
      end

      # The hash that the browser checks `redoc_js_source` against. It is known for
      # the default source only; for another, nil means no check.
      #
      # @return [String, nil] such as `"sha384-..."`
      def redoc_js_integrity
        @redoc_js_integrity || (REDOC_JS_INTEGRITY if redoc_js_source == REDOC_JS_URL)
      end

      # The `<script>` that loads Redoc, which is an ES module.
      #
      # @api private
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
      # The current settings. Change them with {configure}.
      #
      # @return [Configuration]
      def configuration
        @configuration ||= Configuration.new
      end

      # Changes the settings, in an initializer.
      #
      # @example config/initializers/openapi.rb
      #   ActionController::OpenApi.configure do |config|
      #     config.info = { "title" => "My API", "version" => "1.0.0" }
      #   end
      #
      # @yieldparam config [Configuration]
      # @return [void]
      def configure
        yield(configuration)
      end
    end
  end
end
