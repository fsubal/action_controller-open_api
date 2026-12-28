require "spec_helper"
require "tmpdir"
require "fileutils"
require "active_record"

RSpec.describe ActionController::OpenApi::ModelCheck do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname(dir)
      example.run
    end
  end

  def create_file(file, content)
    path = @root.join("app/views", file)
    FileUtils.mkdir_p(path.dirname)
    path.write(content)
  end

  # `columns` are types by name, which end with "?" where the column can be null.
  def define_model(name, columns, enums: {}, aliases: {}, &)
    columns_hash = columns.to_h do |column, type|
      [column.to_s, double(name: column.to_s, type: type.to_s.delete_suffix("?").to_sym, null: type.end_with?("?"))]
    end
    readers = ActiveRecord::AttributeMethods::GeneratedAttributeMethods.new
    [*columns_hash.keys, *aliases.keys].each { |column| readers.define_method(column) {} }

    model = Class.new { include readers }
    model.define_singleton_method(:type_for_attribute) { |column| Struct.new(:type).new(columns_hash[column].type) }
    {
      columns_hash: columns_hash, table_name: "#{name.downcase}s", table_exists?: true, abstract_class?: false, primary_key: "id",
      defined_enums: enums, attribute_aliases: aliases, define_attribute_methods: true
    }.each { |method, value| model.define_singleton_method(method) { value } }
    model.class_eval(&) if block_given?
    stub_const(name, model)
  end

  def response(schema)
    "responses: { 200: { content: { application/json: { schema: #{schema} } } } }\n"
  end

  def request(schema)
    "requestBody: { content: { application/json: { schema: #{schema} } } }\n"
  end

  def check
    described_class.new(root: @root, view_paths: [@root.join("app/views")])
  end

  # Issues of a response, or a request, with these properties of a User.
  def issues_of(properties, direction = :response)
    create_file("users/show.schema.yaml", send(direction, "{ x-model: User, properties: { #{properties} } }"))
    subject = check
    (subject.errors + subject.warnings).map { |issue| "#{issue.severity}: #{issue.message}" }
  end

  describe "a response" do
    it "is wrong where a column can be null and the property can't, named by the partial's file" do
      define_model("User", { id: "integer?", name: "string?", email: "string" })
      create_file("users/_user.schema.yaml", <<~YAML)
        x-model: User
        properties: { id: { type: integer }, name: { type: string }, email: { type: string } }
      YAML
      create_file("users/show.schema.yaml", response("{ $ref: ./_user.schema.yaml }"))
      create_file("users/index.schema.yaml", response("{ type: array, items: { $ref: ./_user.schema.yaml } }"))

      subject = check
      expect(subject.errors.map(&:to_s)).to eq [
        "error: app/views/users/_user.schema.yaml: name: users.name can be null, but the schema doesn't allow null. " \
        "Allow it, or make the column NOT NULL"
      ]
      expect(subject.warnings).to be_empty
      expect([subject.checked_count, subject.unchecked_count]).to eq [3, 0]
    end

    it "allows null in each way that a schema can say it" do
      define_model("User", { name: "string?" })

      ['{ type: [string, "null"] }', "{ enum: [a, null] }", '{ anyOf: [{ type: string }, { type: "null" }] }', "{}", "true"].each do |schema|
        expect(issues_of("name: #{schema}")).to be_empty, schema
      end
      ['{ type: [string, "null"], enum: [a] }', '{ type: [string, "null"], allOf: [{ type: string }] }', "{ const: a }"].each do |schema|
        expect(issues_of("name: #{schema}")).to contain_exactly(/can be null/), schema
      end
    end

    it "is wrong where the type doesn't fit the column's" do
      define_model("User", { age: "integer", born_on: "date", price: "decimal", settings: "json", score: "float" })

      expect(issues_of("age: { type: string }")).to eq ["error: age: users.age is of type integer, which the schema's type doesn't fit"]
      expect(issues_of("score: { type: integer }")).to contain_exactly(/of type float/)
      expect(issues_of("price: { type: boolean }")).to contain_exactly(/of type decimal/)
      expect(issues_of("age: { type: number }, born_on: { type: string, format: date }, settings: { type: object }")).to be_empty
      expect(issues_of("price: { type: string }")).to be_empty
      expect(issues_of("price: { type: number }")).to be_empty
    end

    it "is suspect where it lacks a value of the enum" do
      define_model("User", { role: "integer" }, enums: { "role" => { "admin" => 0, "member" => 1 } })

      expect(issues_of("role: { enum: [admin] }")).to eq ["warning: role: the schema doesn't allow member, of the enum users.role"]
      expect(issues_of("role: { type: integer }")).to eq ["error: role: users.role is an enum, which the schema's type doesn't fit"]
      expect(issues_of("role: { enum: [admin, member] }")).to be_empty
      expect(issues_of("role: { type: string }")).to be_empty
    end
  end

  describe "a request" do
    it "is suspect where it allows null for a NOT NULL column, other than the primary key" do
      define_model("User", { id: "integer", name: "string", nick: "string?" })

      expect(issues_of('id: { type: [integer, "null"] }, name: { type: [string, "null"] }', :request))
        .to eq ["warning: name: the schema allows null, but users.name is NOT NULL"]
      expect(issues_of("nick: { type: string }", :request)).to be_empty
    end

    it "is suspect where it has a value that the enum doesn't" do
      define_model("User", { role: "integer" }, enums: { "role" => { "admin" => 0 } })

      expect(issues_of("role: { enum: [admin, 0, owner] }", :request))
        .to eq ["warning: role: the schema allows owner, which the enum users.role doesn't have"]
    end
  end

  it "checks a schema for both the request and the response that use it" do
    define_model("User", { name: "string", nick: "string?" })
    create_file("users/_user.schema.yaml", 'x-model: User
properties: { name: { type: [string, "null"] }, nick: { type: string } }')
    create_file("users/update.schema.yaml", request("{ $ref: ./_user.schema.yaml }") + response("{ $ref: ./_user.schema.yaml }"))

    expect(check.errors.map(&:message)).to contain_exactly(/nick: users.nick can be null/)
    expect(check.warnings.map(&:message)).to contain_exactly(/name: the schema allows null/)
  end

  it "leaves alone what has no column, an overridden reader or x-column: false" do
    define_model("User", { name: "string?", nick: "string?" }) { def name = "always" }

    expect(issues_of("name: { type: string }, nick: { type: string, x-column: false }, full: { type: string }")).to be_empty
    expect([check.checked_count, check.unchecked_count]).to eq [0, 3]
  end

  it "takes the column that x-column or an alias names" do
    define_model("User", { created_at: "datetime?" }, aliases: { "since" => "created_at" })

    expect(issues_of("createdAt: { type: string, x-column: created_at }, since: { type: string }"))
      .to contain_exactly(/createdAt: users.created_at can be null/, /since: users.created_at can be null/)
    expect(issues_of("createdAt: { type: string, x-column: made_at }")).to contain_exactly(/x-column "made_at" is not a column of users/)
  end

  it "reads the properties of allOf, and of variants only what all of them refuse" do
    define_model("User", { name: "string?" })
    named = "properties: { name: { type: string } }"
    create_file("users/show.schema.yaml", response("{ x-model: User, allOf: [{ #{named} }] }"))
    expect(check.errors.size).to eq 1

    create_file("users/show.schema.yaml", response("{ x-model: User, oneOf: [{ #{named} }, { properties: { name: { type: 'null' } } }] }"))
    expect(check.errors).to be_empty
  end

  it "checks a nested schema against its own model, and one that refers to itself once" do
    define_model("User", { name: "string?" })
    define_model("Post", { title: "string?" })
    create_file("users/_user.schema.yaml", <<~YAML)
      x-model: User
      properties:
        name: {}
        manager: { $ref: ./_user.schema.yaml }
        post: { $ref: "#/$defs/Post" }
      $defs:
        Post: { x-model: Post, properties: { title: { type: string } } }
    YAML
    create_file("users/show.schema.yaml", response("{ $ref: ./_user.schema.yaml }"))

    expect(check.errors.map(&:to_s)).to contain_exactly(%r{app/views/users/_user.schema.yaml: title: posts.title can be null})
  end

  it "reports a name that is no model with a table" do
    stub_const("Plain", Class.new)

    %w[Plain Missing 1].each do |name|
      create_file("users/show.schema.yaml", response("{ x-model: #{name} }"))
      expect(check.errors.map(&:message)).to eq ["x-model #{name == "1" ? 1 : name.inspect} is not a model with a table"]
    end
  end

  it "has nothing to check without x-model" do
    create_file("users/show.schema.yaml", response("{ type: object }"))
    expect(check.any?).to be false
  end
end
