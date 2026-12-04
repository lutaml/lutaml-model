# frozen_string_literal: true

require "bundler/gem_tasks"

# Guard the rspec/rubocop requires so the file loads with only `rake` +
# `bundler` available.
begin
  require "rspec/core/rake_task"
  RSpec::Core::RakeTask.new(:spec)
rescue LoadError
end

begin
  require "rubocop/rake_task"
  RuboCop::RakeTask.new
rescue LoadError
end

Dir.glob("lib/tasks/**/*.rake").each { |r| load r }

task default: %i[spec rubocop]
