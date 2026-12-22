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
      count = candidates.update_all(is_death_year_estimated: false, updated_at: Time.current)
      People::DetailPageDependencies.expire_all if count.positive?
      puts "Marked #{count} death years exact."
    else
      puts "#{candidates.count} death years would be marked exact."
    end
  end

  task reindex: :environment do
    CensusYears.each do |year|
      PgSearch::Multisearch.rebuild(CensusRecord.for_year(year))
    end
  end

  task audit_names: :environment do
    Person.includes(:names).find_each do |person|
      person.names.each(&:save)
      variant_names = person.variant_names
      next if variant_names.blank?

      found_primary_name = false
      variant_names.each do |name|
        if name.first_name == person.first_name && name.last_name == person.last_name
          if found_primary_name
            Flag.create(
              flaggable: person,
              reason: 'incorrect',
              message: "Possible extra name variant: first name \"#{name.first_name}\" and last name \"#{name.last_name}\"."
            )
          else
            found_primary_name = true
          end
        end

        next unless name.name == person.name

        Flag.create(
          flaggable: person,
          reason: 'incorrect',
          message: "Possible extra name variant: first name \"#{name.first_name}\" and last name \"#{name.last_name}\"."
        )
      end
    end
  end
end
