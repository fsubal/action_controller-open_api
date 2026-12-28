require "fileutils"

module ActionController
  module OpenApi
    # Everything that a frontend in another repository needs, as one directory to hand
    # over: the schema files, their routes and the document. The files keep their paths
    # from the root, which is how the TypeScript content mapper finds their routes.
    class SchemaExport
      DOCUMENT = "openapi.json"
      PAGE = "index.html"

      class DirectoryNotEmptyError < Error
        def initialize(directory)
          super("#{directory} is not empty. Delete it or name another directory, " \
                "so that no schema file of an earlier export is left in it")
        end
      end

      # `document` is a Document, whose controllers limit all of the export.
      # `npm_package` is the `name` and `version` for a package.json, or nil for none.
      def initialize(root:, view_paths:, document: Document.new(nil), npm_package: nil)
        @root = Pathname(root.to_s)
        @view_paths = view_paths
        @controllers = document.controllers
        @routes = RouteExporter.new(root: root, view_paths: view_paths, controllers: @controllers)
        @document = DocumentBuilder.new(view_paths: view_paths, info: document.info,
                                        security_schemes: document.security_schemes, controllers: @controllers)
        @npm_package = npm_package
      end

      # The routes that were left out, as in RouteExporter.
      def skipped
        @routes.skipped
      end

      # The content of each file, by its path in the directory.
      def files
        document = @document.to_json
        files = schema_files.merge(
          RouteExporter::FILE => @routes.to_json,
          DOCUMENT => document,
          PAGE => StaticPage.new(document).to_html
        )
        files["package.json"] = package_json if @npm_package
        files
      end

      def write(directory)
        directory = Pathname(directory.to_s)
        # Before anything is written, since a schema file that can't be read raises.
        contents = files
        raise DirectoryNotEmptyError, directory if directory.exist? && !(directory.directory? && directory.empty?)

        contents.each do |file, content|
          path = directory.join(file)
          FileUtils.mkdir_p(path.dirname)
          path.binwrite(content)
        end
      end

      private

      # Partials too, and every file as it was written, but for the names of models.
      def schema_files
        files = schema_paths.to_h { |path| [path.relative_path_from(@root).to_s, path] }
        # An engine's own views, which are not the application's to hand over.
        files.reject { |file, _| file.start_with?("../") }.sort.to_h.transform_values { |path| ModelAnnotations.strip_text(path, path.binread) }
      end

      # Of some controllers, only the partials they refer to: another may be private.
      def schema_paths
        return @view_paths.flat_map { |view_path| Pathname(view_path.to_s).glob("**/#{SchemaFile::GLOB}") } unless @controllers

        SchemaFinder.new(@view_paths).find_all(controllers: @controllers).flat_map do |entry|
          [entry[:path], *PartialSchemas.paths(entry[:path], entry[:controller_path])]
        end
      end

      # `type` is for TypeScript's `module: nodenext`, which otherwise takes the schema
      # files for CommonJS.
      def package_json
        "#{JSON.pretty_generate({ **@npm_package, "type" => "module" })}\n"
      end
    end
  end
end
