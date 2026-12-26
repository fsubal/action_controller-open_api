module ActionController
  module OpenApi
    # One of several documents of an application, such as a public and a private API's,
    # as `config.document` defines it.
    class Document
      NAME = /\A[\w-]+\z/

      attr_accessor :info, :security_schemes
      attr_reader :name, :controllers

      # `controllers` is nil for the document of an application that defines none, which has all.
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
      def controllers=(paths)
        @controllers = Array(paths).map { |path| path.to_s.gsub(%r{\A/+|/+\z}, "") }
      end

      def validate!
        return unless controllers.nil? || controllers.empty? || controllers.include?("")

        raise DocumentError, "The document #{name} needs `controllers`, such as [\"api/#{name}\"]"
      end
    end
  end
end
