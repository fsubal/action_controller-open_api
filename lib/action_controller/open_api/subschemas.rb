module ActionController
  module OpenApi
    # Finds the schemas in an operation or in another schema, each with a JSON Pointer to it.
    #
    # Only the keywords that hold schemas are followed. What other members hold, such as
    # `x-ui`, is data, whatever its keys are.
    #
    # @api private
    module Subschemas
      SCHEMA = %w[additionalProperties unevaluatedProperties items unevaluatedItems contains propertyNames not if then else contentSchema].freeze
      BY_NAME = %w[properties patternProperties dependentSchemas $defs].freeze
      LISTS = %w[allOf anyOf oneOf prefixItems].freeze

      class << self
        # The schema itself and all below it that are objects.
        def each(schema, pointer = "", &block)
          return enum_for(:each, schema, pointer) unless block
          return unless schema.is_a?(Hash)

          yield schema, pointer
          SCHEMA.each { |key| each(schema[key], join(pointer, key), &block) }
          BY_NAME.each { |key| members(schema[key]).each { |name, child| each(child, join(pointer, key, name), &block) } }
          LISTS.each { |key| list(schema[key]).each_with_index { |child, index| each(child, join(pointer, key, index), &block) } }
        end

        # What is validated of an operation: its parameters, body, responses and their media
        # types, which are objects.
        def parts(operation)
          bodies = [[operation["requestBody"], "/requestBody"], *members(operation["responses"]).map { |status, value| [value, join("/responses", status)] }]
          contents = bodies.flat_map do |body, pointer|
            content = body.is_a?(Hash) ? body["content"] : nil
            members(content).map { |type, value| [value, join(pointer, "content", type)] }
          end
          [*parameters(operation), *bodies, *contents].select { |part, _| part.is_a?(Hash) }
        end

        def parameters(operation)
          list(operation["parameters"]).each_with_index.map { |value, index| [value, join("/parameters", index)] }
        end

        # The schemas of those parts and the operation's `$defs`, whatever they are.
        def of_operation(operation)
          schemas = parts(operation).select { |part, _| part.key?("schema") }.map { |part, pointer| [part["schema"], join(pointer, "schema")] }
          schemas + members(operation["$defs"]).map { |name, schema| [schema, join("/$defs", name)] }
        end

        def join(pointer, *segments)
          [pointer, *segments.map { |segment| segment.to_s.gsub("~", "~0").gsub("/", "~1") }].join("/")
        end

        private

        def members(value)
          value.is_a?(Hash) ? value : {}
        end

        def list(value)
          value.is_a?(Array) ? value : []
        end
      end
    end
  end
end
