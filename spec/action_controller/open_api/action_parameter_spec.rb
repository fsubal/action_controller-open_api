require "spec_helper"

RSpec.describe ActionController::OpenApi::ActionParameter do
  def body_permit_list(schema, defs: {})
    described_class.new(schema, defs: defs).body_permit_list
  end

  def query_permit_list(schema, defs: {})
    described_class.new(schema, defs: defs).query_permit_list
  end

  describe "permit lists" do
    context "with requestBody (application/json)" do
      it "permits scalar properties" do
        schema = {
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "name" => { "type" => "string" },
                    "age" => { "type" => "integer" }
                  }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to contain_exactly(:name, :age)
      end

      it "permits nested object properties" do
        schema = {
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "address" => {
                      "type" => "object",
                      "properties" => {
                        "city" => { "type" => "string" },
                        "zip" => { "type" => "string" }
                      }
                    }
                  }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to eq [{ address: [:city, :zip] }]
      end

      it "permits array of scalars" do
        schema = {
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "tags" => { "type" => "array", "items" => { "type" => "string" } }
                  }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to eq [{ tags: [] }]
      end

      it "permits array of objects" do
        schema = {
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "items" => {
                      "type" => "array",
                      "items" => {
                        "type" => "object",
                        "properties" => {
                          "id" => { "type" => "integer" },
                          "name" => { "type" => "string" }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to eq [{ items: [:id, :name] }]
      end

      it "permits nullable nested objects (type: [object, null])" do
        schema = {
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "typography" => {
                      "type" => ["object", "null"],
                      "properties" => {
                        "content" => { "type" => "string" },
                        "font_size" => { "type" => "integer" }
                      }
                    },
                    "tags" => {
                      "type" => ["array", "null"],
                      "items" => { "type" => "string" }
                    }
                  }
                }
              }
            }
          }
        }

        # The names alone let null through
        expect(body_permit_list(schema)).to contain_exactly(
          :typography, :tags,
          { typography: [:content, :font_size] },
          { tags: [] }
        )
      end

      it "resolves $ref from $defs" do
        defs = {
          "Item" => {
            "type" => "object",
            "properties" => {
              "id" => { "type" => "integer" },
              "name" => { "type" => "string" }
            }
          }
        }
        schema = {
          "$defs" => defs,
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => { "$ref" => "#/$defs/Item" }
              }
            }
          }
        }

        expect(body_permit_list(schema, defs: defs)).to contain_exactly(:id, :name)
      end
    end

    context "with requestBody (multipart/form-data)" do
      it "permits form fields from multipart schema" do
        schema = {
          "requestBody" => {
            "content" => {
              "multipart/form-data" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "title" => { "type" => "string" },
                    "attachment" => { "type" => "string", "format" => "binary" }
                  }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to contain_exactly(:title, :attachment)
      end
    end

    context "with several kinds of body" do
      def body(content)
        { "requestBody" => { "content" => content.transform_values { |name| name && { "schema" => { "properties" => { name => {} } } } } } }
      end

      it "takes the schema of the request's media type, or else JSON's" do
        schema = body("application/json" => "json", "multipart/form-data" => "form", "application/x-www-form-urlencoded" => nil)
        permitted = ->(media_type) { described_class.new(schema, media_type: media_type).body_permit_list }

        expect(permitted.call("multipart/form-data")).to eq [:form]
        expect(permitted.call("application/x-www-form-urlencoded")).to eq [:json]
        expect(permitted.call(nil)).to eq [:json]
      end

      it "permits a urlencoded body and other JSON types" do
        ["application/x-www-form-urlencoded", "application/vnd.api+json"].each do |media_type|
          expect(body_permit_list(body(media_type => "a"))).to eq [:a]
        end
      end
    end

    context "with compositions and free-form objects" do
      def permit_body(schema, defs: {})
        body_permit_list({ "requestBody" => { "content" => { "application/json" => { "schema" => schema } } } }, defs: defs)
      end

      it "collects the properties of allOf, anyOf and oneOf" do
        a = { "properties" => { "a" => { "type" => "string" }, "o" => { "properties" => { "x" => {} } } } }
        b = { "properties" => { "b" => { "type" => "string" }, "o" => { "properties" => { "y" => {} } } } }

        %w[allOf anyOf oneOf].each do |key|
          expect(permit_body({ key => [{ "$ref" => "#/$defs/A" }, b] }, defs: { "A" => a })).to eq [:a, { o: [:x, :y] }, :b]
        end
      end

      it "permits anything in a free-form object, but not beside named properties alone" do
        named = { "type" => "object", "properties" => { "a" => {} } }

        expect(permit_body({ "properties" => { "o" => { "type" => "object" } } })).to eq [{ o: {} }]
        expect(permit_body({ "properties" => { "o" => named.merge("additionalProperties" => true) } })).to eq [{ o: {} }]
        expect(permit_body({ "properties" => { "o" => named } })).to eq [{ o: [:a] }]
        expect(permit_body({ "properties" => { "o" => { "type" => "object", "additionalProperties" => false } } })).to eq [{ o: [] }]
      end
    end

    context "with query parameters" do
      it "permits arrays and objects" do
        ids = { "name" => "ids", "in" => "query", "schema" => { "type" => "array", "items" => { "type" => "integer" } } }
        filter = { "name" => "filter", "in" => "query", "schema" => { "type" => "object", "properties" => { "age" => { "type" => "integer" } } } }

        expect(query_permit_list({ "parameters" => [ids, filter] })).to eq [{ ids: [] }, { filter: [:age] }]
      end

      it "permits query parameters by name" do
        schema = {
          "parameters" => [
            { "name" => "page", "in" => "query", "schema" => { "type" => "integer" } },
            { "name" => "per_page", "in" => "query", "schema" => { "type" => "integer" } }
          ]
        }

        expect(query_permit_list(schema)).to contain_exactly(:page, :per_page)
      end

      it "excludes path, header and cookie parameters" do
        schema = {
          "parameters" => [
            { "name" => "id", "in" => "path", "schema" => { "type" => "integer" } },
            { "name" => "X-Api-Key", "in" => "header", "schema" => { "type" => "string" } },
            { "name" => "session", "in" => "cookie", "schema" => { "type" => "string" } },
            { "name" => "q", "in" => "query", "schema" => { "type" => "string" } }
          ]
        }

        expect(query_permit_list(schema)).to contain_exactly(:q)
      end
    end

    context "with a schema that refers to itself" do
      def body(schema)
        { "requestBody" => { "content" => { "application/json" => { "schema" => schema } } } }
      end

      def ref(name)
        { "$ref" => "#/$defs/#{name}" }
      end

      it "raises an error that names the property" do
        defs = { "Comment" => { "properties" => { "text" => { "type" => "string" }, "replies" => { "type" => "array", "items" => ref("Comment") } } } }

        expect { body_permit_list(body("properties" => { "comment" => ref("Comment") }), defs: defs) }
          .to raise_error(ActionController::OpenApi::RecursiveSchemaError, /`comment\.replies`/)
      end

      it "raises for a query parameter, and for definitions that refer to each other" do
        defs = { "A" => { "properties" => { "b" => ref("B") } }, "B" => { "properties" => { "a" => ref("A") } } }
        schema = { "parameters" => [{ "name" => "filter", "in" => "query", "schema" => ref("A") }] }

        expect { query_permit_list(schema, defs: defs) }.to raise_error(ActionController::OpenApi::RecursiveSchemaError, /`filter\.b\.a`/)
      end

      it "permits a free-form object, whose depth doesn't matter" do
        defs = { "Tree" => { "properties" => { "child" => ref("Tree") }, "additionalProperties" => true } }

        expect(body_permit_list(body("properties" => { "tree" => ref("Tree") }), defs: defs)).to eq [{ tree: {} }]
      end

      it "permits a definition that is only used twice, also inside an alternative to itself" do
        name = { "properties" => { "first" => { "type" => "string" } } }
        defs = { "Name" => name, "Pair" => { "properties" => { "left" => ref("Name"), "right" => ref("Name") } } }

        expect(body_permit_list(body("anyOf" => [ref("Name"), ref("Pair")]), defs: defs)).to eq [:first, { left: [:first] }, { right: [:first] }]
      end
    end

    context "with both requestBody and query parameters" do
      it "keeps them apart" do
        schema = {
          "parameters" => [
            { "name" => "locale", "in" => "query", "schema" => { "type" => "string" } }
          ],
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => { "name" => { "type" => "string" } }
                }
              }
            }
          }
        }

        expect(body_permit_list(schema)).to eq [:name]
        expect(query_permit_list(schema)).to eq [:locale]
      end
    end

    context "with no requestBody or parameters" do
      it "returns empty lists" do
        schema = { "responses" => {} }
        expect(body_permit_list(schema)).to eq []
        expect(query_permit_list(schema)).to eq []
      end
    end
  end
end
