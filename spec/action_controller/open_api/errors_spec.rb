require "spec_helper"

RSpec.describe ActionController::OpenApi::Error do
  it "is a StandardError" do
    expect(described_class.superclass).to eq StandardError
  end
end

RSpec.describe ActionController::OpenApi::MissingSchemaError do
  it "is an ActionController::OpenApi::Error" do
    expect(described_class.superclass).to eq ActionController::OpenApi::Error
  end

  it "builds a message with controller_path and action_name" do
    ex = described_class.new("items", "show")

    expect(ex.message).to include("items#show")
    expect(ex.message).to include("app/views/items/show.schema.{json,jsonc,yaml,yml}")
  end
end

RSpec.describe ActionController::OpenApi::RequestValidationError do
  it "is an ActionController::OpenApi::Error" do
    expect(described_class.superclass).to eq ActionController::OpenApi::Error
  end

  it "stores validation_errors and builds a message" do
    errors = [{ "error" => "missing param" }, { "error" => "bad type" }]
    ex = described_class.new(errors)

    expect(ex.validation_errors).to eq errors
    expect(ex.message).to eq "Request validation failed: missing param, bad type"
  end
end

RSpec.describe ActionController::OpenApi::ResponseValidationError do
  it "is an ActionController::OpenApi::Error" do
    expect(described_class.superclass).to eq ActionController::OpenApi::Error
  end

  it "stores validation_errors and builds a message" do
    errors = [{ "error" => "wrong type" }]
    ex = described_class.new(errors)

    expect(ex.validation_errors).to eq errors
    expect(ex.message).to eq "Response validation failed: wrong type"
  end
end

[
  ActionController::OpenApi::RequestValidationError,
  ActionController::OpenApi::ResponseValidationError
].each do |error_class|
  RSpec.describe error_class do
    it "moves details from validation_errors to unsafe_details" do
      errors = [
        { "error" => "too short", "details" => { "data" => "hunter2" } },
        { "error" => "missing", "parameter" => "id", "in" => "query" }
      ]
      ex = described_class.new(errors)

      expect(ex.validation_errors).to eq [
        { "error" => "too short" },
        { "error" => "missing", "parameter" => "id", "in" => "query" }
      ]
      expect(ex.unsafe_details).to eq [{ "data" => "hunter2" }]
      expect(errors.first).to have_key("details")
    end

    it "moves details under a symbol key too" do
      ex = described_class.new([{ error: "too short", details: { "data" => "hunter2" } }])

      expect(ex.validation_errors).to eq [{ error: "too short" }]
      expect(ex.unsafe_details).to eq [{ "data" => "hunter2" }]
    end

    it "has no unsafe_details when no error has details" do
      expect(described_class.new([{ "error" => "missing" }]).unsafe_details).to eq []
    end
  end
end
