# frozen_string_literal: true

require 'rails_helper'
require 'tempfile'

RSpec.describe 'Census coverage import', type: :request do
  include_context 'CSV download verification'
  include CensusPublicationSettings

  let!(:locality) { create(:locality) }
  let(:columns) { %w[locality_slug census_year expected_records target_basis source scope_note] }

  def sign_in_administrator
    administrator = create(:administrator)
    post user_session_path, params: { user: { email: administrator.email, password: 'b1g_sekrit' } }
  end

  def upload_csv(*rows, headers: columns)
    contents = CSV.generate do |csv|
      csv << headers
      rows.each { |row| csv << row }
    end
    post_csv(contents)
  end

  def post_csv(content)
    Tempfile.create(['coverage', '.csv']) do |file|
      file.write(content)
      file.flush
      post import_census_coverage_localities_path, params: {
        file: Rack::Test::UploadedFile.new(file.path, 'text/csv')
      }
    end
  end

  it 'links to the upload page and downloads a blank template for the database localities' do
    sign_in_administrator
    another_locality = create(:locality, name: 'Town of Caroline')

    get census_coverages_path
    expect(response.body).to include(census_coverage_import_localities_path)
    expect(response.body).to include('Set your first coverage targets', 'Enter a target manually',
                                     census_coverage_locality_path(another_locality))

    get census_coverage_import_localities_path
    expect(response).to have_http_status(:ok)
    html = Nokogiri::HTML(response.body)
    expect(html.at_css('input[type="file"]')['name']).to eq('file')
    template_link = html.at_css("a[href='#{census_coverage_template_localities_path}']")
    expect(template_link.text).to eq('Download the CSV template')
    expect(template_link['rel']).to be_nil
    prompt = html.at_css('textarea[readonly]').text
    expect(prompt).to include('Published population', 'scope_note', CensusYears::YEARS.join(', '))
    expect(prompt).to include("#{locality.name} (`#{locality.slug}`)", 'Town of Caroline (`town-of-caroline`)')

    download_csv census_coverage_template_localities_path
    expect(response.media_type).to eq('text/csv')
    rows = CSV.parse(response.body, headers: true)
    expect(rows.headers).to eq(['locality_name', *columns])
    expected_rows = [locality, another_locality].flat_map do |record|
      CensusYears::YEARS.map { |year| [record.name, record.slug, year.to_s] }
    end
    expect(rows.map { |row| row.fields('locality_name', 'locality_slug', 'census_year') })
      .to match_array(expected_rows)
    expect(rows['expected_records']).to all(be_nil)
  end

  it 'uploads an edited copy of the exported template and shows the target in a signed-in reader’s summary' do
    sign_in_administrator
    set_census_publication(1910, public: true)
    village = create(:locality, name: '+Québec, "North"')
    create(:census1910_record, locality: village, race: 'W', reviewed_at: Time.current)
    create(:census1910_record, locality: village, race: 'B', reviewed_at: nil)
    download_csv census_coverage_template_localities_path
    template = CSV.parse(response.body, headers: true)
    target = template.find { |row| row['locality_slug'] == village.slug && row['census_year'] == '1910' }
    expect(target['locality_name']).to eq("'#{village.name}")
    target['expected_records'] = '42'
    target['target_basis'] = 'Published population'
    target['source'] = '1910 Census, Table 1'
    target['scope_note'] = 'Excludes the separately listed village, "South".'
    spreadsheet_csv = "\uFEFF#{template.to_csv}"

    post_csv spreadsheet_csv
    expect(response).to have_http_status(:see_other)
    follow_redirect!
    expect(response.body).to include('1 created', "#{template.size - 1} skipped")
    expect(village.census_coverages.sole).to have_attributes(
      census_year: 1910, expected_records: 42, source: target['source'], scope_note: target['scope_note']
    )
    expect(locality.census_coverages).to be_empty

    post_csv spreadsheet_csv
    expect(response).to have_http_status(:see_other)
    follow_redirect!
    expect(response.body).to include('0 created, 0 updated, 1 unchanged')

    reader = create(:active_user)
    visitor = open_session
    visitor.post user_session_path, params: { user: { email: reader.email, password: 'b1g_sekrit' } }
    visitor.get census_summary_path(year: 1910, facet: 'race', summary_locality: village.id)
    expect(visitor.response).to have_http_status(:ok)
    expect(visitor.response.parsed_body.text).to include(
      '2 transcribed / 42 expected', '1 reviewed', target['source'], target['scope_note']
    )
  end

  it 'imports valid CSVs and reports row errors without saving partial changes' do
    sign_in_administrator
    target = [locality.slug, 1910, 1_646, 'Published population', '1910 Census, Table 1']
    upload_csv(target, [locality.slug, 1920])
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(census_coverage_import_localities_path)
    follow_redirect!
    expect(response.body).to include('Import complete.', '1 created', '1 skipped')
    expect(locality.census_coverages.sole.expected_records).to eq(1_646)

    upload_csv([locality.slug, 1900, 1_938, 'Published population', '1910 Census, Table 1'], ['unknown', 1910])
    expect(response).to have_http_status(422)
    expect(response.body).to include('Row 3', 'unknown locality')
    expect(locality.census_coverages.pluck(:census_year)).to eq([1910])
  end

  it 'rejects malformed, incomplete or oversized targets without saving a preceding update' do
    sign_in_administrator
    coverage = locality.census_coverages.create!(census_year: 1910, expected_records: 40,
                                                 target_basis: 'Published population', source: 'Original source')
    valid_update = [locality.slug, 1910, 41, 'Published population', 'Corrected source']
    invalid_targets = [
      [[locality.slug, 1920, '12.5', 'Published population', '1920 Census'], 'must be an integer'],
      [[locality.slug, 1920, 12, 'Published population'], "Source can't be blank"],
      [[locality.slug, 1920, 2_147_483_648, 'Published population', '1920 Census'], 'Expected records']
    ]

    invalid_targets.each do |invalid_row, message|
      upload_csv(valid_update, invalid_row)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.text).to include('Row 3', message)
      expect(coverage.reload).to have_attributes(expected_records: 40, source: 'Original source')
      expect(locality.census_coverages.pluck(:census_year)).to eq([1910])
    end
  end

  it 'rejects data beyond the CSV headers without silently discarding it or saving previous rows' do
    sign_in_administrator
    valid = [locality.slug, 1910, 41, 'Published population', '1910 Census']
    extra_field = [locality.slug, 1920, 42, 'Published population', '1920 Census', nil, 'Unheaded value']

    upload_csv(extra_field)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.text).to include('Row 2', 'data in a column with no header')

    upload_csv(valid, extra_field)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.text).to include('Row 3', 'data in a column with no header')
    expect(locality.census_coverages).to be_empty
  end

  it 'rejects populated cells under empty or whitespace headers' do
    sign_in_administrator
    row = [locality.slug, 1910, 41, 'Published population', '1910 Census', nil, 'Unheaded value']

    [nil, " \t"].each do |blank_header|
      upload_csv(row, headers: [*columns, blank_header])

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body.text).to include('Row 2', 'data in a column with no header')
      expect(locality.census_coverages).to be_empty
    end
  end

  it 'permits spare empty cells and ignores named reference columns' do
    sign_in_administrator
    headers = [*columns, 'locality_name', nil, ' ', nil]
    row = [locality.slug, 1910, 41, 'Published population', '1910 Census', nil, locality.name, nil, ' ', nil, nil]

    upload_csv(row, headers:)

    expect(response).to have_http_status(:see_other)
    expect(locality.census_coverages.sole.expected_records).to eq(41)
  end

  it 'requires administrator access to download a template or import targets' do
    get census_coverage_template_localities_path
    expect(response).not_to have_http_status(:ok)

    upload_csv([locality.slug, 1910, 1_646, 'Published population', '1910 Census, Table 1'])
    expect(response).not_to have_http_status(:ok)
    expect(CensusCoverage.count).to eq(0)
  end
end
