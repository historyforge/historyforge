# frozen_string_literal: true

require 'rails_helper'

RSpec.shared_context 'photograph evidence' do
  let(:editor) { create(:administrator) }
  let(:documents) { SearchDocument.where(source_type: 'photograph') }

  def photograph(**attributes)
    Rails.root.join('public/favicon-32x32.png').open('rb') do |file|
      Photograph.create!(created_by: editor, **attributes,
                         file: { io: file, filename: 'favicon.png', content_type: 'image/png' })
    end
  end

  def matches(query)
    documents.where("search_vector @@ to_tsquery('simple', ?)", query).pluck(:source_id, :result_type, :result_id)
  end
end

RSpec.describe 'Photograph publication in global search', type: :request do
  include Devise::Test::IntegrationHelpers
  include_context 'photograph evidence'

  def visible
    GlobalSearch::Ranking.new(filter: 'photograph').visible_documents.pluck(:result_id)
  end

  it 'checks the creator and reviewer on the live photograph even when its text is unchanged' do
    owner = create(:active_user)
    photo = photograph(caption: 'Quarry', created_by: owner)
    expect(GlobalSearch::Search.call('Quarry', user: owner).hits.sole.record).to eq(photo)
    expect(GlobalSearch::Search.call('Quarry', user: create(:active_user)).hits).to be_empty
    photo.review!(editor)
    photo.update!(reviewed_at: nil)
    expect(GlobalSearch::Search.call('Quarry', user: owner).hits).to be_empty
    expect(GlobalSearch::Search.call('Quarry', user: editor).hits.sole.record).to eq(photo)
  end

  it 'indexes caption and description before review and follows corrections, withdrawal and destruction' do
    sign_in editor
    photo = photograph(caption: 'Mill Street', description: 'Workers building bridges')
    expect(matches('mill:A & street:A & bridg:D')).to eq([[photo.id, 'photograph', photo.id]])
    expect(visible).to be_empty
    put review_photograph_path(photo)
    expect(response).to redirect_to(photograph_path(photo))
    expect(visible).to eq([photo.id])
    expect(matches('mill:A & street:A & bridg:D')).to eq([[photo.id, 'photograph', photo.id]])
    patch photograph_path(photo), params: { photograph: { caption: 'Quarry' } }
    expect(response).to have_http_status(:redirect)
    expect(matches('mill')).to be_empty
    expect(matches('quarry:A & bridg:D')).to eq([[photo.id, 'photograph', photo.id]])
    photo.reload.update!(description: 'Carriages')
    expect(matches('bridg')).to be_empty
    expect(matches('carriag:D')).to eq([[photo.id, 'photograph', photo.id]])
    photo.update!(reviewed_at: nil)
    expect(visible).to be_empty
    photo.review!(editor)
    expect(visible).to eq([photo.id])
    photo.destroy!
    expect(documents).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Photograph, 'public fields' do
  include_context 'photograph evidence'

  it 'excludes linked names and reviewer metadata from saves and rebuilds' do
    hidden = create(:building, name: 'Secretwarehouse')
    person = create(:person, last_name: 'Linkedname')
    photo = photograph(reviewed_at: Time.current, caption: 'Canal', location: 'Vault', creator: 'Photographer',
                       identifier: 'Accession', notes: 'Private', date_text: 'Undated', buildings: [hidden])
    photo.update!(people: [person], caption: 'Waterfront')
    expect(photo.reload.searchable_text).to include('Linkedname', 'Private', 'Vault')
    words = Arel.sql('tsvector_to_array(search_vector)')
    expect(documents.pick(words)).to eq(['waterfront'])
    photo.update!(buildings: [], people: [], notes: 'Other')
    expect(documents.pick(words)).to eq(['waterfront'])
    documents.delete_all
    expect(GlobalSearch::Maintenance.new('photograph').rebuild).to eq(1)
    expect(documents.pick(words)).to eq(['waterfront'])
  end

  it 'keeps a reviewed photograph with no public text free of searchable terms' do
    photo = photograph(reviewed_at: Time.current, notes: 'Vault')
    expect(documents.pluck(:source_id, Arel.sql('length(search_vector)'))).to eq([[photo.id, 0]])
    expect(GlobalSearch::Maintenance.new('photograph').verify).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Photograph, 'maintenance' do
  include_context 'photograph evidence'

  it 'refreshes only the selected IDs and repairs the remaining drift through a scoped rebuild' do
    first, second, third = Array.new(3) { photograph(reviewed_at: Time.current, caption: 'Canal') }
    first.update_columns(caption: 'Harbor')
    second.delete
    third.update_columns(description: 'Sailboats')
    maintenance = GlobalSearch::Maintenance.new('photograph')
    expect(maintenance.verify.pluck('problem', 'count')).to eq([['changed', 2], ['extra', 1]])
    GlobalSearch::DocumentWriter.refresh('photograph', ids: [first.id, second.id])
    expect(matches('harbor')).to eq([[first.id, 'photograph', first.id]])
    expect(matches('canal')).to eq([[third.id, 'photograph', third.id]])
    expect(maintenance.verify.sole.fetch('example_id')).to eq(third.id)
    expect(maintenance.rebuild).to eq(1)
    expect(matches('sailboat:D')).to eq([[third.id, 'photograph', third.id]])
    expect(maintenance.verify).to be_empty
  end
end

RSpec.describe GlobalSearch::Documents::Photograph, 'index failure' do
  include_context 'photograph evidence'

  it 'aborts creation when the index rejects the document' do
    ApplicationRecord.connection.execute('ALTER TABLE search_documents ADD CONSTRAINT reject_photo ' \
                                         "CHECK (source_type <> 'photograph')")
    expect do
      Photograph.transaction(requires_new: true) { photograph(caption: 'Canal') }
    end.to raise_error(ActiveRecord::StatementInvalid, /reject_photo/)
    expect(Photograph.where(caption: 'Canal')).to be_empty
    expect(documents).to be_empty
  end
end
