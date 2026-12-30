# frozen_string_literal: true

namespace :search do
  desc 'Rebuild every search document or one permanent source (e.g. search:rebuild[us_federal_1920])'
  task :rebuild, [:source] => :environment do |_, args|
    count = GlobalSearch::Maintenance.new(args[:source]).rebuild
    puts "Rebuilt #{args[:source] || 'all sources'}. Documents changed: #{count}."
  end

  desc 'Check search documents without changing them (optionally pass one permanent source)'
  task :verify, [:source] => :environment do |_, args|
    differences = GlobalSearch::Maintenance.new(args[:source]).verify
    differences.each do |row|
      warn "#{row.fetch('source_type')} #{row.fetch('problem')}: #{row.fetch('count')} " \
           "(example source ID #{row.fetch('example_id')})"
    end
    abort 'Search documents differ from their sources.' if differences.any?

    puts "Verified search documents for #{args[:source] || 'all sources'}."
  end
end
