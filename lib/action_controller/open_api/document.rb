module ActionController
  module OpenApi
    # One of several documents of an application, such as a public and a private API's,
    # as {Configuration#document} defines it.
    class Document
      # @api private
      NAME = /\A[\w-]+\z/

      # The document's [Info Object](https://spec.openapis.org/oas/v3.1.0#info-object).
      #
      # @return [Hash, nil]
      attr_accessor :info

      # The document's `components/securitySchemes`, by name.
      #
      # @return [Hash{String => Hash}, nil]
      attr_accessor :security_schemes

      # @return [String, nil] nil if the application defines no documents
      attr_reader :name

      # The controller paths that the document is limited to.
      #
      # @return [Array<String>, nil] nil for all, if the application defines no documents
      attr_reader :controllers

      # `controllers` is nil for the document of an application that defines none, which has all.
      #
      # @api private
      def initialize(name, controllers: nil, info: nil, security_schemes: nil)
        @name = name&.to_s
        @controllers = controllers
        @info = info
        @security_schemes = security_schemes
        # It is the name of a directory too.
        raise DocumentError, "#{name.inspect} can't name a document: use letters, digits, _ and -" unless @name.nil? || @name.match?(NAME)
      end

      # Controller paths, each with all that is below it: `api/public` has `api/public/items`
      # and not `api/public_internal`.
      #
      # @example
      #   document.controllers = ["api/public"]
      #
      # @param paths [Array<String>, String]
      def controllers=(paths)
        @controllers = Array(paths).map { |path| path.to_s.gsub(%r{\A/+|/+\z}, "") }
      end

      # @api private
      def validate!
        return unless controllers.nil? || controllers.empty? || controllers.include?("")

        raise DocumentError, "The document #{name} needs `controllers`, such as [\"api/#{name}\"]"
      end
    end
  end
end
