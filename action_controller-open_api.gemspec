require_relative "lib/action_controller/open_api/version"

Gem::Specification.new do |spec|
  spec.name        = "action_controller-open_api"
  spec.version     = ActionController::OpenApi::VERSION
  spec.authors     = ["fsubal"]
  spec.email       = ["fsubal@users.noreply.github.com"]
  spec.homepage    = "https://github.com/fsubal/action_controller-open_api"
  spec.summary     = "OpenAPI integration for ActionController"
  spec.description = "A Rails plugin that generates OpenAPI documentation from schema files placed alongside your views, and validates requests and responses against those schemas at runtime."
  spec.license     = "MIT"

  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["documentation_uri"] = "https://www.rubydoc.info/gems/#{spec.name}"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.chdir(File.expand_path(__dir__)) do
    Dir["{lib}/**/*", "CHANGELOG.md", "MIT-LICENSE", "README.md", ".yardopts"]
  end

  spec.require_paths = ["lib"]

  spec.required_ruby_version = ">= 3.1"

  spec.add_dependency "railties", ">= 7.0"
  spec.add_dependency "actionpack", ">= 7.0"
  spec.add_dependency "json_schemer", ">= 2.0"

  spec.add_development_dependency "rake"
  spec.add_development_dependency "rspec"
  spec.add_development_dependency "rails"
end
