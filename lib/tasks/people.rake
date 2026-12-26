# frozen_string_literal: true

namespace :people do
  desc 'Preview census-based birth year recalculation. Set APPLY=1 to save changes.'
  task recalculate_birth_years: :environment do
    apply = ENV['APPLY'] == '1'
    report = { mode: apply ? 'apply' : 'dry_run', examined: 0, changed: 0, no_usable_estimate: 0,
               added: 0, cleared: 0, shifted_at_least_5_years: 0, skipped_concurrent_changes: 0 }
    shifts = Hash.new(0)
    estimated_people = Person.where(is_birth_year_estimated: true)

    estimated_people.with_census_records.find_each(batch_size: 500) do |person|
      previous = person.birth_year
      estimate = person.estimated_birth_year
      report[:examined] += 1
      report[:no_usable_estimate] += 1 if estimate.nil?
      next if previous == estimate

      if apply
        # Update only the derived value, bypassing callbacks and PaperTrail. If the Person
        # changed since the batch was read, leave the newer version for a subsequent run.
        updated = estimated_people.where(id: person.id, birth_year: previous, updated_at: person.updated_at)
                                  .update_all(birth_year: estimate, updated_at: Time.current)
        if updated.zero?
          report[:skipped_concurrent_changes] += 1
          next
        end
        People::DetailPageDependencies.expire_people(person.id)
      end

      report[:changed] += 1
      if previous.nil?
        report[:added] += 1
      elsif estimate.nil?
        report[:cleared] += 1
      else
        shift = estimate - previous
        shifts[shift] += 1
        report[:shifted_at_least_5_years] += 1 if shift.abs >= 5
      end
    end

    puts JSON.pretty_generate(report.merge(shifts_in_years: shifts.sort.to_h))
  end

  desc 'Preview legacy estimated death years last updated before BEFORE (ISO 8601). Set APPLY=1 to mark them exact.'
  task mark_legacy_death_years_exact: :environment do
    cutoff = Time.iso8601(ENV.fetch('BEFORE'))
    candidates = Person.where(is_death_year_estimated: true, updated_at: ...cutoff).where.not(death_year: nil)

    if ENV['APPLY'] == '1'
      count = Person.transaction do
        ids = candidates.order(:id).lock.pluck(:id)
        next 0 if ids.empty?

        updated = candidates.where(id: ids).update_all(is_death_year_estimated: false, updated_at: Time.current)
        unless updated == ids.size
          raise ActiveRecord::RecordNotSaved, "Expected to mark #{ids.size} locked death years exact, marked #{updated}."
        end

        People::DetailPageDependencies.expire_people(*ids)
        updated
      end
      puts "Marked #{count} death years exact."
    else
      puts "#{candidates.count} death years would be marked exact."
    end
  end

  desc 'Refresh searchable Person names and flag duplicate first-and-last-name pairs'
  task audit_names: :environment do
    People::AuditNames.call
  end
end
