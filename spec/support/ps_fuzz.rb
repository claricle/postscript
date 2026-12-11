# frozen_string_literal: true

# Bounded, reproducible lexer inputs without changing Ruby's global RNG.
module PsFuzz
  class LexerInputs
    ESCAPES = [
      '\\n', '\\r', '\\t', '\\b', '\\f', '\\\\', '\\(', '\\)',
      "\\\n", "\\\r", "\\\r\n", '\\q', '\\8', '\\9'
    ].freeze
    HEX_DIGITS = "0123456789abcdefABCDEF".chars.freeze
    HEX_SPACE = ["", " ", "\t", "\r", "\n", "\f"].freeze
    HEX_JUNK = ['g', '%', '(', '\\', "\xff".b].freeze

    def initialize(seed:)
      @random = Random.new(seed)
    end

    # Cycle through families so even a small run exercises each scanner.
    def generate(count:)
      Array.new(count) do |index|
        case index % 4
        when 0 then literal_string
        when 1 then hex_string
        when 2 then comment
        when 3 then mixed_source
        end
      end
    end

    private

    def mixed_source
      [literal_string, hex_string, comment].shuffle(random: @random).join("\n")
    end

    def literal_string
      body = string_body
      depth = @random.rand(1..5)
      nested = ("(" * depth) + body + (")" * depth)
      case @random.rand(4)
      when 0 then nested
      when 1 then nested.byteslice(0, nested.bytesize - 1)
      when 2 then "(#{body}\\" # Stray backslash at EOF.
      when 3 then "#{nested})" # Unmatched closing parenthesis.
      end
    end

    def string_body
      octals = (1..3).map do |width|
        digits = Array.new(width) { @random.rand(8).to_s }.join
        "\\#{digits}"
      end
      parts = ESCAPES + octals + ["100%", random_bytes]
      parts.shuffle(random: @random).join
    end

    def hex_string
      # Odd counts are intentional; the lexer keeps the final nibble.
      digits = Array.new((2 * @random.rand(0..12)) + 1) do
        HEX_DIGITS.sample(random: @random) + HEX_SPACE.sample(random: @random)
      end.join
      case @random.rand(4)
      when 0 then "<#{digits}>"
      when 1 then "<#{digits}"
      when 2 then "<#{digits}#{HEX_JUNK.sample(random: @random)}>"
      when 3 then "<>"
      end
    end

    def comment
      prefix = ["% ", "%%"].sample(random: @random)
      ending = ["", "\n", "\r", "\r\n"].sample(random: @random)
      "#{prefix}() <> \\ % #{random_bytes}#{ending}(after) 42"
    end

    def random_bytes
      Array.new(@random.rand(0..16)) { @random.rand(256) }.pack("C*")
    end
  end
end
