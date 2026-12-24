source "https://rubygems.org"

gemspec

# CI sets it, to test each version of Rails that the gem supports.
gem "rails", "~> #{ENV["RAILS_VERSION"]}.0" if ENV["RAILS_VERSION"]

gem "rake"
gem "puma"
gem "rubocop", require: false
gem "rubocop-rake", require: false
gem "rubocop-rspec", require: false
