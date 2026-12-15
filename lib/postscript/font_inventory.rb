# frozen_string_literal: true

module Postscript
  # Static font declarations in a parsed program; does not execute PostScript
  # or resolve computed names. Procedures are inspected whether called or not.
  #
  # FontInventory.call(program) returns frozen entries, sorted by name.
  # classification is :embedded, :referenced or :"standard-14" (an unembedded
  # standard font). font_type and cid_font_type retain the declared numbers,
  # or nil when unknown. Embedding takes precedence over references.
  #
  # Resource boundaries supply names for otherwise anonymous dictionaries.
  class FontInventory
    STANDARD_14 = %w[
      Courier Courier-Bold Courier-Oblique Courier-BoldOblique
      Helvetica Helvetica-Bold Helvetica-Oblique Helvetica-BoldOblique
      Times-Roman Times-Bold Times-Italic Times-BoldItalic Symbol ZapfDingbats
    ].freeze

    Entry = Struct.new(:name, :classification, :font_type, :cid_font_type,
                       keyword_init: true)

    def self.call(program)
      new(program).call
    end

    def initialize(program)
      @program = program
      @fonts = {}
    end

    def call
      scan_program
      @fonts.values.sort_by(&:name).each(&:freeze).freeze
    end

    private

    def record(name, embedded: false, font_type: nil, cid_font_type: nil)
      return if name.to_s.empty?

      entry = @fonts[name] ||= new_entry(name)
      entry.classification = :embedded if embedded
      entry.font_type = font_type unless font_type.nil?
      entry.cid_font_type = cid_font_type unless cid_font_type.nil?
    end

    def new_entry(name)
      classification = STANDARD_14.include?(name) ? :'standard-14' : :referenced
      Entry.new(
        name: name.dup.freeze,
        classification: classification,
      )
    end

    # Only resource boundaries split a sequence. Other DSC comments may
    # appear between an operator and its operands.
    def scan_program
      resources = []
      start = 0
      each_resource_boundary do |position, text|
        scan_sequence(@program.body[start...position], resources.last)
        start = position
        update_resources(resources, text)
      end
      scan_sequence(@program.body[start..], resources.last)
    end

    def each_resource_boundary
      needed_at = nil
      @program.dsc_comments.each do |comment|
        text = comment.text.strip
        needed_at = scan_needed(text, comment.position, needed_at)
        next unless text.match?(/\A%%(?:Begin|End)(?:Resource|Font)\b/)

        yield comment.position, text
      end
    end

    def scan_needed(text, position, needed_at)
      case text
      when /\A%%DocumentNeededResources:\s*(.*)\z/
        needed_resources(Regexp.last_match(1))
        position
      when /\A%%\+\s*(.*)\z/
        return unless position == needed_at

        needed_resources(Regexp.last_match(1))
        position
      end
    end

    def update_resources(resources, text)
      if text.start_with?("%%End")
        resources.pop
      else
        name = text[/\A%%BeginResource:\s*(?:font|CIDFont)\s+(\S+)/, 1] ||
          text[/\A%%BeginFont:\s*(\S+)/, 1]
        resources << name
        record(name, embedded: true)
      end
    end

    def needed_resources(text)
      kind, *names = text.split
      return unless kind == "font"

      names.each { |name| record(name) }
    end

    # Track lexical dictionary scopes, not the execution stack. This keeps
    # nested FontInfo/Private dictionaries from supplying the parent's type.
    def scan_sequence(nodes, resource = nil)
      scopes = [{}]
      nodes.each_with_index do |node, index|
        name = exchanged_name(nodes, index) || resource
        scan_scope(node, scopes, name)
        scan_node(node, name)
        scan_operator(nodes, index)
      end
      scopes.each do |entries|
        scan_font_dictionary(entries, resource: resource)
      end
    end

    def scan_scope(node, scopes, resource)
      case node
      when Model::Operators::Dictionary::Begin
        scopes << {}
      when Model::Operators::Dictionary::End
        return if scopes.length == 1

        entries = scopes.pop
        scan_font_dictionary(entries, resource: scopes.one? ? resource : nil)
      when Model::Operators::Dictionary::Def
        scopes.last[literal_name(node.key)] = node.value
      end
    end

    # Both currentdict end and << ... >> can precede /Name exch definefont.
    def exchanged_name(nodes, index)
      return unless nodes[index + 2].is_a?(Model::Operators::Stack::Exch)

      op = nodes[index + 3]
      return unless op.is_a?(Model::UnknownOperator)
      return unless op.keyword == "definefont"

      literal_name(nodes[index + 1])
    end

    def scan_node(node, resource = nil)
      case node
      when Model::Operators::Font::Findfont
        record(literal_name(node.name))
      when Model::Literals::Procedure
        scan_sequence(node.body)
      when Model::Literals::ArrayLiteral
        scan_sequence(node.elements)
      when Model::Literals::Dictionary
        scan_font_dictionary(node.entries, resource: resource)
        node.entries.each_value { |value| scan_node(value) }
      end
    end

    def scan_operator(nodes, index)
      node = nodes[index]
      return unless node.is_a?(Model::UnknownOperator) && index >= 2

      name = literal_name(nodes[index - 2])
      operand = nodes[index - 1]
      case node.keyword
      when "selectfont"
        record(name) if font_scale?(operand)
      when "definefont"
        defined_font(name, operand)
      end
    end

    def defined_font(name, operand)
      case operand
      when Model::Literals::Dictionary
        scan_font_dictionary(operand.entries, name: name)
      when Model::Operators::Stack::Exch
        record(name, embedded: true)
      end
    end

    def font_scale?(node)
      node.is_a?(Model::Literals::Number) ||
        node.is_a?(Model::Literals::ArrayLiteral)
    end

    def scan_font_dictionary(entries, name: nil, resource: nil)
      font_type = number(entries["FontType"])
      cid_font_type = number(entries["CIDFontType"])
      return if name.nil? && font_type.nil? && cid_font_type.nil?

      name ||= dictionary_name(entries) || resource
      record(name, embedded: true, font_type: font_type,
                   cid_font_type: cid_font_type)
    end

    def dictionary_name(entries)
      literal_name(entries["CIDFontName"]) || literal_name(entries["FontName"])
    end

    def literal_name(node)
      case node
      when Model::Literals::Name then node.value if node.literal?
      when Model::Literals::StringLiteral then node.value
      end
    end

    def number(node)
      node.value if node.is_a?(Model::Literals::Number)
    end
  end
end
