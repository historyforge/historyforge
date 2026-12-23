# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Guest redirects', type: :request do
  include Devise::Test::IntegrationHelpers

  it 'redirects a guest who lacks access and reloads the Turbo header without a flash' do
    get users_path

    expect(response).to redirect_to(root_path)
    expect(response.headers['Turbo-Visit-Control']).to eq('reload')
    expect(flash).to be_empty
  end

  it 'stores the requested media form and redirects to sign-in without a flash' do
    path = new_photograph_path
    get path

    expect(response).to redirect_to(new_user_session_path)
    expect(session[:user_return_to]).to eq(path)
    expect(flash).to be_empty
  end

  describe 'contact submissions' do
    let(:contact) do
      {
        name: 'Census reader',
        email: 'reader@example.test',
        subject: 'Local archives',
        message: 'I have a question about a record.'
      }
    end

    before do
      allow_any_instance_of(ContactsController).to receive(:using_recaptcha?).and_return(false)
    end

    it 'delivers a guest submission and redirects home without a flash' do
      expect { post contacts_path, params: { contact: } }
        .to change(Contact, :count).by(1).and(change { ActionMailer::Base.deliveries.size }.by(1))

      expect(response).to redirect_to(root_path)
      expect(flash).to be_empty
    end

    it 'keeps the success notice for a signed-in submission' do
      sign_in create(:active_user)

      post contacts_path, params: { contact: }

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq('Thanks! Your message has been sent.')
    end
  end
end
