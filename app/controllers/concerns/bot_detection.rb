# frozen_string_literal: true

module BotDetection
  extend ActiveSupport::Concern

  BOT_PATTERNS = [
    # Search engine crawlers
    /slurp/i, # Yahoo
    /sogou/i,
    /ia_archiver/i,
    # AI agents and LLM crawlers
    /chatgpt/i, # ChatGPT
    /anthropic/i, # Anthropic (Claude)
    /claude/i, # Claude
    /perplexity/i, # Perplexity AI
    /bingpreview/i, # Bing Chat/Preview
    # General bot patterns (keep these last as they're broader)
    /crawler/i,
    /spider/i,
    /bot/i
  ].freeze

  def bot?
    user_agent = request.user_agent.to_s
    BOT_PATTERNS.any? { |pattern| user_agent.match?(pattern) }
  end
end

