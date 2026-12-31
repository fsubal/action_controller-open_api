source "https://rubygems.org"

gemspec

# CI sets it, to test each version of Rails that the gem supports.
if ENV["RAILS_VERSION"]
  gem "rails", "~> #{ENV["RAILS_VERSION"]}.0"
  # `render json:` of Rails before 8.1 passes an option that json 3 refuses.
  gem "json", "< 3" if Gem::Version.new(ENV["RAILS_VERSION"]) < Gem::Version.new("8.1")
end

gem "rake"
gem "puma"
gem "redcarpet", require: false # renders the Markdown for yard
gem "rubocop", require: false
gem "rubocop-rake", require: false
gem "rubocop-rspec", require: false
gem "yard", require: false
