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
  # DSC comments survive in header.custom, without body positions, so resource
  # types are associated by dictionary names, never by comment proximity.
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
      scan_comments
      scan_sequence(@program.body)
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

    def scan_comments
      needed = false
      @program.header.custom.each_key do |comment|
        case comment
        when /\ADocumentNeededResources:\s*(.*)\z/
          needed = true
          needed_resources(Regexp.last_match(1))
        when /\A\+\s*(.*)\z/
          needed_resources(Regexp.last_match(1)) if needed
        else
          needed = false
          embedded_resource(comment)
        end
      end
    end

    def embedded_resource(comment)
      resource = comment.match(/\ABeginResource:\s+(?:font|CIDFont)\s+(\S+)/)
      record(resource[1], embedded: true) if resource
    end

    def needed_resources(text)
      kind, *names = text.split
      return unless kind == "font"

      names.each { |name| record(name) }
    end

    # Track lexical dictionary scopes, not the execution stack. This keeps
    # nested FontInfo/Private dictionaries from supplying the parent's type.
    def scan_sequence(nodes)
      scopes = [{}]
      nodes.each_with_index do |node, index|
        scan_scope(node, scopes)
        scan_node(node)
        scan_operator(nodes, index)
      end
      scopes.each { |entries| scan_font_dictionary(entries) }
    end

    def scan_scope(node, scopes)
      case node
      when Model::Operators::Dictionary::Begin
        scopes << {}
      when Model::Operators::Dictionary::End
        scan_font_dictionary(scopes.pop) if scopes.length > 1
      when Model::Operators::Dictionary::Def
        scopes.last[literal_name(node.key)] = node.value
      end
    end

    def scan_node(node)
      case node
      when Model::Operators::Font::Findfont
        record(literal_name(node.name))
      when Model::Literals::Procedure
        scan_sequence(node.body)
      when Model::Literals::ArrayLiteral
        scan_sequence(node.elements)
      when Model::Literals::Dictionary
        scan_font_dictionary(node.entries)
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
      return unless operand.is_a?(Model::Literals::Dictionary)

      scan_font_dictionary(operand.entries, name: name)
    end

    def font_scale?(node)
      node.is_a?(Model::Literals::Number) ||
        node.is_a?(Model::Literals::ArrayLiteral)
    end

    def scan_font_dictionary(entries, name: nil)
      font_type = number(entries["FontType"])
      cid_font_type = number(entries["CIDFontType"])
      return if name.nil? && font_type.nil? && cid_font_type.nil?

      name ||= literal_name(entries["CIDFontName"]) ||
        literal_name(entries["FontName"])
      record(name, embedded: true, font_type: font_type,
                   cid_font_type: cid_font_type)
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
