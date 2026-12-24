require "spec_helper"

RSpec.describe ActionController::OpenApi::ActionParameter do
  def permit_list(schema, defs: {})
    described_class.new(schema, defs: defs).permit_list
  end

  describe "#permit_list" do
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

        expect(permit_list(schema)).to contain_exactly(:name, :age)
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

        expect(permit_list(schema)).to eq [{ address: [:city, :zip] }]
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

        expect(permit_list(schema)).to eq [{ tags: [] }]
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

        expect(permit_list(schema)).to eq [{ items: [:id, :name] }]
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
        expect(permit_list(schema)).to contain_exactly(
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

        expect(permit_list(schema, defs: defs)).to contain_exactly(:id, :name)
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

        expect(permit_list(schema)).to contain_exactly(:title, :attachment)
      end
    end

    context "with several kinds of body" do
      def body(content)
        { "requestBody" => { "content" => content.transform_values { |name| name && { "schema" => { "properties" => { name => {} } } } } } }
      end

      it "takes the schema of the request's media type, or else JSON's" do
        schema = body("application/json" => "json", "multipart/form-data" => "form", "application/x-www-form-urlencoded" => nil)
        permitted = ->(media_type) { described_class.new(schema, media_type: media_type).permit_list }

        expect(permitted.call("multipart/form-data")).to eq [:form]
        expect(permitted.call("application/x-www-form-urlencoded")).to eq [:json]
        expect(permitted.call(nil)).to eq [:json]
      end

      it "permits a urlencoded body and other JSON types" do
        ["application/x-www-form-urlencoded", "application/vnd.api+json"].each do |media_type|
          expect(permit_list(body(media_type => "a"))).to eq [:a]
        end
      end
    end

    context "with compositions and free-form objects" do
      def permit_body(schema, defs: {})
        permit_list({ "requestBody" => { "content" => { "application/json" => { "schema" => schema } } } }, defs: defs)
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

        expect(permit_list({ "parameters" => [ids, filter] })).to eq [{ ids: [] }, { filter: [:age] }]
      end

      it "permits query parameters by name" do
        schema = {
          "parameters" => [
            { "name" => "page", "in" => "query", "schema" => { "type" => "integer" } },
            { "name" => "per_page", "in" => "query", "schema" => { "type" => "integer" } }
          ]
        }

        expect(permit_list(schema)).to contain_exactly(:page, :per_page)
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

        expect(permit_list(schema)).to contain_exactly(:q)
      end
    end

    context "with both requestBody and query parameters" do
      it "combines both" do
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

        expect(permit_list(schema)).to contain_exactly(:name, :locale)
      end
    end

    context "with no requestBody or parameters" do
      it "returns an empty list" do
        schema = { "responses" => {} }
        expect(permit_list(schema)).to eq []
      end
    end
  end
end
