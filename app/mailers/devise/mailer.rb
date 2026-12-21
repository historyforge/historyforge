# frozen_string_literal: true

module Devise
  # Sends account notifications using the site's configured HistoryForge addresses.
  class Mailer < ApplicationMailer
    include Devise::Mailers::Helpers
    layout 'historyforge_mailer'

    def confirmation_instructions(record, token, opts = {})
      @token = token
      devise_mail(record, :confirmation_instructions, mailer_options(opts))
    end

    def reset_password_instructions(record, token, opts = {})
      @token = token
      devise_mail(record, :reset_password_instructions, mailer_options(opts))
    end

    # @param record [User] the account whose access is locked
    # @param token [String] the raw, single-use token to include in the unlock URL
    # @param opts [Hash] optional message headers
    # @return [Mail::Message] unlock instructions addressed to the account email by default
    def unlock_instructions(record, token, opts = {})
      @token = token
      devise_mail(record, :unlock_instructions, mailer_options(opts))
    end

    def email_changed(record, opts = {})
      devise_mail(record, :email_changed, mailer_options(opts))
    end

    def password_change(record, opts = {})
      devise_mail(record, :password_change, mailer_options(opts))
    end

    private

    def mailer_options(opts)
      opts.merge from: "HistoryForge <#{AppConfig[:mail_from]}>",
                 reply_to: "HistoryForge <#{AppConfig[:contact_email]}>"
    end
  end
end

