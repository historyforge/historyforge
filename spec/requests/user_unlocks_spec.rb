# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'User unlocks', type: :request do
  let(:user) { create(:administrator) }

  it 'locks the account at the failed-attempt limit and accepts the password after email unlock' do
    user.update!(failed_attempts: User.maximum_attempts - 1)

    expect do
      post user_session_path, params: { user: { email: user.email, password: 'wrong-password' } }
    end.to change(ActionMailer::Base.deliveries, :size).by(1)
    expect(user.reload).to be_access_locked

    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq([user.email])
    expect(mail.subject).to eq('Unlock your HistoryForge account')

    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
    get users_path
    expect(response).to redirect_to(root_path)

    get emailed_unlock_path(mail)
    expect(response).to redirect_to(new_user_session_path)
    expect(user.reload).not_to be_access_locked
    expect(user.failed_attempts).to eq(0)

    get emailed_unlock_path(mail)
    expect(response.body).to include('This unlock link is invalid or has already been used.')

    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
    get users_path
    expect(response).to have_http_status(:ok)
  end

  it 'resends unlock instructions from the sign-in page and preserves a disabled account' do
    user.update!(enabled: false, locked_at: Time.current)

    get new_user_session_path
    sign_in_page = Nokogiri::HTML(response.body)
    expect(sign_in_page.at_css("a[href='#{new_user_unlock_path}']")).to be_present

    get new_user_unlock_path
    form = Nokogiri::HTML(response.body).at_css("form[action='#{user_unlock_path}']")
    expect(form.at_css("input[name='user[email]'].form-control")).to be_present

    expect do
      post user_unlock_path, params: { user: { email: user.email } }
    end.to change(ActionMailer::Base.deliveries, :size).by(1)
    expect(response).to redirect_to(new_user_session_path)

    get emailed_unlock_path(ActionMailer::Base.deliveries.last)
    expect(user.reload).not_to be_access_locked
    expect(user.enabled).to be(false)

    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
    get users_path
    expect(response).to redirect_to(root_path)
  end

  it 'allows sign-in after the lock expires' do
    user.update!(locked_at: User.unlock_in.ago - 1.minute, failed_attempts: User.maximum_attempts)

    post user_session_path, params: { user: { email: user.email, password: 'b1g_sekrit' } }
    get users_path
    expect(response).to have_http_status(:ok)
    expect(user.reload.locked_at).to be_nil
    expect(user.failed_attempts).to eq(0)
  end

  # @param mail [Mail::Message] the HTML unlock instructions sent by Devise
  # @return [String] the request path and query from the emailed link
  def emailed_unlock_path(mail)
    html = Nokogiri::HTML((mail.html_part || mail).body.decoded)
    URI.parse(html.at_css('a[href*="unlock_token="]')['href']).request_uri
  end
end
