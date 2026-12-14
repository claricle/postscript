# frozen_string_literal: true

require "spec_helper"

# Round-trip property: for any PS source the parser accepts,
# serializing the parsed program and re-parsing yields an
# equivalent program (modulo formatting normalization).
#
# Catches: serializer missing operands, parser losing information,
# serializer re-emitting in a non-canonical form. It describes parse
# and serialize together, not one class.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "postscript round-trip property" do
  fixtures = [
    "simple square (path + fill)",
    "color operators (rgb / gray / cmyk / hsb)",
    "graphics state (gsave / grestore / setlinewidth / setdash)",
    "transformations (translate / scale / rotate)",
    "procedures (/foo { ... } def foo)",
    "text operators (findfont / scalefont / setfont / show)",
  ].zip(
    [
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        newpath
        10 10 moveto
        90 10 lineto
        90 90 lineto
        10 90 lineto
        closepath
        fill
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        1 0 0 setrgbcolor
        0.5 setgray
        0.1 0.2 0.3 0.4 setcmykcolor
        0.7 0.5 0.3 sethsbcolor
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        gsave
        2 setlinewidth
        [5 3] 1 setdash
        newpath 10 10 moveto 90 90 lineto stroke
        grestore
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        gsave
        10 20 translate
        2 3 scale
        45 rotate
        newpath 0 0 moveto 10 0 lineto 10 10 lineto closepath fill
        grestore
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        /sq { newpath 0 0 moveto 10 0 lineto 10 10 lineto closepath fill } def
        sq
        showpage
      PS
      <<~PS,
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 100
        /Helvetica findfont 12 scalefont setfont
        10 50 moveto (Hello) show
        showpage
      PS
    ],
  )

  fixtures.each do |description, source|
    it "round-trips #{description}" do
      program1 = Postscript.parse(source)
      ps1 = Postscript.serialize(program1)
      program2 = Postscript.parse(ps1)
      ps2 = Postscript.serialize(program2)
      # Idempotent after the first round-trip.
      expect(ps2).to eq(ps1)
      # And both have a valid header.
      expect(ps1).to start_with("%!PS-Adobe-")
      expect(ps1).to include("%%EndComments")
      expect(ps1).to include("showpage")
    end
  end

  it "preserves BoundingBox across round-trip" do
    src = "%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 200 150\nshowpage\n"
    program = Postscript.parse(src)
    expect(program.header.bounding_box).to eq([0.0, 0.0, 200.0, 150.0])
    serialized = Postscript.serialize(program)
    reprogram = Postscript.parse(serialized)
    expect(reprogram.header.bounding_box).to eq([0.0, 0.0, 200.0, 150.0])
  end

  it "preserves HiResBoundingBox across round-trip" do
    src = "%!PS-Adobe-3.0\n%%HiResBoundingBox: 0.0 0.0 99.5 49.5\nshowpage\n"
    program = Postscript.parse(src)
    expect(program.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 49.5])
    serialized = Postscript.serialize(program)
    reprogram = Postscript.parse(serialized)
    expect(reprogram.header.hires_bounding_box).to eq([0.0, 0.0, 99.5, 49.5])
  end

  it "preserves eps: flag across round-trip when eps: true" do
    src = "%!PS-Adobe-3.0\nshowpage\n"
    program = Postscript.parse(src)
    serialized_eps = Postscript.serialize(program, eps: true)
    expect(serialized_eps).to include("%!PS-Adobe-3.0 EPSF-3.0")
  end

  it "round-trips dictionaries and arrays holding operators" do
    src = <<~PS
      << /PageSize [612 792] >> pop
      /d << /p { 1 2 add } >> def
      [ 1 2 add ] pop
    PS
    program1 = Postscript.parse(src)
    ps1 = Postscript.serialize(program1)
    program2 = Postscript.parse(ps1)
    expect(Postscript.serialize(program2)).to eq(ps1)
  end

  [
    "%%Flag\n%%+ x\n",
    "%%Flag\n%%+ x\n%%+ y\n%%Flag: \n%%+ z\n",
    "%%Flag: \n%%+ x\n%%Flag\n%%+ y\n%%+ z\n",
  ].each do |comments|
    it "round-trips colon-less DSC continuations in #{comments.inspect}" do
      source = "%%Creator: Example\n%%LanguageLevel: 3\n" \
               "#{comments}%%EndComments\nshowpage\n"
      program = Postscript.parse(source)
      serialized = Postscript.serialize(program)
      reparsed = Postscript.parse(serialized)

      expect(serialized).to include(comments)
      expect(reparsed.header.custom).to eq(program.header.custom)
      expect(reparsed.header.to_h).to eq(program.header.to_h)
      expect(Postscript.serialize(reparsed)).to eq(serialized)
    end
  end

  it "keeps needed resources grouped by type when serialized" do
    source = <<~PS
      %%DocumentNeededResources: font Helvetica Times-Roman
      %%+ procset Adobe_CoolType_Core 2.31 0
      %%EndComments
      showpage
    PS
    output = Postscript.serialize(Postscript.parse(source))
    resources = [
      %w[font Helvetica], %w[font Times-Roman],
      %w[procset Adobe_CoolType_Core 2.31 0]
    ]

    expect(output).to include(source)
    expect(Postscript.parse(output).header.document_needed_resources)
      .to eq(resources)
  end

  {
    "DocumentFonts" => [:document_fonts, ""],
    "DocumentNeededResources" => [:document_needed_resources, "font "],
  }.each do |keyword, (field, type)|
    it "wraps #{keyword} within the DSC line limit" do
      fonts = ["F" * 240, *(1..30).map { |i| "Font#{i}-BoldItalic" }]
      source = "%%#{keyword}:\n%%+ #{type}#{fonts.join("\n%%+ #{type}")}\n"
      program = Postscript.parse(source)
      output = Postscript.serialize(program)
      reparsed = Postscript.parse(output)

      expect(output.lines.map { |line| line.chomp.bytesize }.max).to be <= 255
      expect(reparsed.header.public_send(field))
        .to eq(program.header.public_send(field))
    end
  end

  it "keeps continuations attached to typed text comments" do
    title = "%%Title: foo\n%%+ bar\n"
    creator = "%%Creator: Writer\n%%+ Team\n"
    date = "%%CreationDate: 2026-12-11\n%%+ UTC\n"
    source = "#{title}#{creator}#{date}%%Vendor: x\n%%EndComments\nshowpage\n"
    program = Postscript.parse(source)
    output = Postscript.serialize(program)
    header = Postscript.parse(output).header

    expect(output).to include(title, creator, date,
                              "%%Vendor: x\n%%EndComments")
    expect(output).not_to include("\n\n")
    expect(header.to_h).to include(title: "foo\nbar", creator: "Writer\nTeam",
                                   creation_date: "2026-12-11\nUTC")
    expect(program.header.comments).to eq([["Vendor", "x"]])
  end

  context "with page setup comments" do
    let(:pages) do
      <<~PS
        %%Page: first 1
        %%BeginPageSetup
        %%PageMedia: Executive
        %%PageBoundingBox: 26 74 514 605
        1
        setlinewidth
        %%EndPageSetup
        showpage
        %%Page: second 2
        %%BeginPageSetup
        %%PageMedia: A4
        %%PageBoundingBox: 0 0
        %%+ 595 842
        2
        setlinewidth
        %%EndPageSetup
        showpage
      PS
    end
    let(:source) do
      "%%DocumentMedia: Executive 540 720 0 () ()\n%%EndComments\n#{pages}"
    end
    let(:program) { Postscript.parse(source) }
    let(:output) { Postscript.serialize(program) }

    it "keeps page metadata out of the document header" do
      comments = [["DocumentMedia", "Executive 540 720 0 () ()"]]
      expect(program.header.comments).to eq(comments)
      expect(output.split("%%EndComments\n").first)
        .not_to match(/^%%(?:Page|BeginPageSetup|EndPageSetup|\+)/)
    end

    it "preserves setup comments, continuations and code on their own page" do
      expect(output).to include("%%EndComments\n#{pages}")
      expect(Postscript.serialize(Postscript.parse(output))).to eq(output)
    end

    it "keeps the img.ps page setup after its page marker" do
      source = read_fixture("ps2svg/img.ps")
      output = Postscript.serialize(Postscript.parse(source))
      page_comments = /^%%(?:
        Page:|(?:Begin|End)PageSetup|PageMedia:|PageBoundingBox:
      )/x
      header, body = output.split("%%EndComments\n", 2)

      expect(header).not_to match(page_comments)
      expect(body.lines.grep(page_comments))
        .to eq(source.lines.grep(page_comments))
    end
  end

  context "with resource comments and a page trailer" do
    let(:body) do
      <<~PS
        %%BeginProlog
        %%BeginResource:  procset Foo 1.0 0
        /foo
        {
        1
        }
        def
        %%EndResource
        %%EndProlog
        %%BeginSetup
        %%IncludeResource:  font Helvetica
        %%EndSetup
        %%Page: 1 1
        showpage
        %%PageTrailer
        %%Trailer
        %%EOF
      PS
    end

    it "preserves their spelling and position in the body" do
      program = Postscript.parse("%%Pages: 1\n%%EndComments\n#{body}")
      output = Postscript.serialize(program)

      expect(output.split("%%EndComments\n", 2).last).to eq(body)
      expect(program.header.comments).to be_empty
      expect(Postscript.serialize(Postscript.parse(output))).to eq(output)
    end
  end

  context "with a DSC document" do
    let(:source) do
      <<~PS
        %!PS-Adobe-3.0 EPSF-3.0
        %%Creator: Example writer
        %%CreationDate: 2026-12-11
        %%LanguageLevel: 2
        %%BoundingBox: 0 0 200 150
        %%Title: Two pages
        %%Pages: 2 1
        %%DocumentFonts: Helvetica
        %%+ Times-Roman
        %%DocumentNeededResources: font Helvetica
        %%+ procset Example 1.0 0
        %%DocumentProcessColors: Cyan Magenta
        %%+ Yellow Black
        %%DocumentCustomColors: (Spot Red)
        %%+ (Spot Blue)
        %%Vendor: first: value
        %%+ more detail
        %%Vendor: second value
        %%Flag
        %%Empty:
        %%EndComments
        %%BeginProlog
        /unit { 1 } def
        %%EndProlog
        %%BeginSetup
        1 setlinewidth
        %%EndSetup
        %%Page:   (First page)  1
        showpage
        %%Page: second 2
        showpage
        %%Trailer
        %%EOF
      PS
    end
    let(:program) { Postscript.parse(source) }
    let(:serialized) { Postscript.serialize(program, eps: true) }
    let(:reparsed) { Postscript.parse(serialized) }

    def body_snapshot(body)
      body.map do |node|
        if node.is_a?(Postscript::Model::Program::DSCMarker)
          [node.class, node.text, node.keyword, node.value]
        else
          Marshal.dump(node)
        end
      end
    end

    it "preserves the typed header, comments and complete body" do
      expect(reparsed.header.to_h).to eq(program.header.to_h)
      expect(body_snapshot(reparsed.body)).to eq(body_snapshot(program.body))
      expect(Postscript.serialize(reparsed, eps: true)).to eq(serialized)
    end

    it "writes the markers unchanged and in their original order" do
      marker_pattern = /^%%(?:Page:|(?:Begin|End)(?:Prolog|Setup)|Trailer)/
      expect(serialized.lines.grep(marker_pattern))
        .to eq(source.lines.grep(marker_pattern))
      expect(serialized).to include("%%Vendor: first: value\n%%+ more detail\n")
      expect(serialized.scan("%%Vendor:").length).to eq(2)
      expect(serialized.scan(/^showpage$/).length).to eq(2)
    end
  end

  {
    "a typed numeric header comment" => "%%Pages: 1",
    "executable code" => "0 pop",
    "a section marker" => "%%BeginSetup",
    "an ordinary comment" => "% separator",
  }.each do |boundary, line|
    context "with an orphan after #{boundary}" do
      let(:source) do
        <<~PS
          %%DocumentFonts: Helvetica
          %%+ Courier
          #{line}
          %%+ orphan
          %%+ another
          %%Vendor: first
          #{line}
          %%+ third
          %%Vendor: last
          showpage
        PS
      end

      it "preserves orphan DSC continuations" do
        program = Postscript.parse(source)
        output = Postscript.serialize(program)
        reparsed = Postscript.parse(output)

        expect(reparsed.header.document_fonts).to eq(%w[Helvetica Courier])
        comments = [
          ["+", "orphan"], ["+", "another"], ["Vendor", "first"],
          ["+", "third"], ["Vendor", "last"]
        ]
        expect(reparsed.header.comments).to eq(comments)
        expect(reparsed.header.custom).to eq(program.header.custom)
        expect(Postscript.serialize(reparsed)).to eq(output)
      end
    end
  end

  {
    "Pages" => "2",
    "BoundingBox" => "0 0 10 10",
    "DocumentFonts" => "Helvetica",
  }.each do |keyword, value|
    it "emits one resolved #{keyword} entry for a deferred trailer value" do
      source = <<~PS
        %%#{keyword}: (atend)
        %%EndComments
        showpage
        %%Trailer
        %%#{keyword}: #{value}
        %%EOF
      PS
      output = Postscript.serialize(Postscript.parse(source))
      expect(output.lines.grep(/^%%#{keyword}:/)).to eq(
        ["%%#{keyword}: #{value}\n"],
      )
    end
  end

  it "round-trips DSC markers beside their array instead of as operands" do
    source = "[\n%%BeginSetup\n1\n%%EndSetup\n] pop\nshowpage\n"
    serialized = Postscript.serialize(Postscript.parse(source))
    reparsed = Postscript.parse(serialized)
    markers = reparsed.body.grep(Postscript::Model::Program::Section)
    array = reparsed.body.grep(Postscript::Model::Literals::ArrayLiteral).first

    expect(markers.map(&:text)).to eq(%w[BeginSetup EndSetup])
    expect(array.elements.map(&:value)).to eq([1])
    expect(Postscript.serialize(reparsed)).to eq(serialized)
  end
end
