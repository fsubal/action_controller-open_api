require "spec_helper"

RSpec.describe ActionController::OpenApi::StaticPage do
  it "has the document in a script, which nothing in the document can end" do
    html = described_class.new(JSON.generate("info" => { "description" => "</script><b>" })).to_html

    expect(html).to include 'var spec = {"info":{"description":"\u003c/script\u003e\u003cb\u003e"}};'
    expect(html).to include ActionController::OpenApi.configuration.redoc_script_tag
  end
end
