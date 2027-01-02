# frozen_string_literal: true

namespace :hfmaps do
  desc 'Preview HFMaps XYZ conversions. Set PUBLISH=id:revision,... to publish only reviewed overlays.'
  task version_overlays: :environment do
    publication = HfmapsPublication.new
    if ENV.key?('PUBLISH')
      tokens = ENV.fetch('PUBLISH').split(',', -1)
      abort 'Expected PUBLISH=id:revision,...' if tokens.empty?
      approvals = {}
      tokens.each do |token|
        match = /\A([1-9]\d*):([a-f0-9]{24})\z/.match(token)
        abort "Invalid approval: #{token}" unless match
        id = match[1].to_i
        abort "Duplicate overlay #{id}" if approvals.key?(id)
        approvals[id] = match[2]
      end
      changes = publication.publish!(approvals)
      puts "Published #{changes.size} overlays"
    else
      changes = publication.preview
      puts "Preview only. #{changes.size} eligible overlays"
    end
    changes.each { |c| puts "#{c.id}:#{c.revision}  #{c.original} -> #{c.replacement}" }
  end
end
