# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Buildings::DetailPageNarratives do
  it 'applies the reader scope to linked people independently of narrative visibility' do
    visible, restricted = create_list(:person, 2)
    story = create(:narrative, created_by: create(:active_user), reviewed_at: Time.current,
                               story: 'Family history', sources: 'Archives', people: [visible, restricted])
    ability = Ability.new(nil)
    ability.cannot :read, Person, id: restricted.id

    entry = described_class.call(narratives: [story], ability:).sole
    expect(entry.narrative).to eq(story)
    expect(entry.people).to eq([visible])
  end
end
