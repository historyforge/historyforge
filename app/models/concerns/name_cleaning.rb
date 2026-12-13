# frozen_string_literal: true

module NameCleaning
  refine String do
    # @return [String] The name with normalized whitespace, periods, and apostrophes.
    def clean
      tr('.', ' ').tr('’', "'").squish
    end
  end
end
