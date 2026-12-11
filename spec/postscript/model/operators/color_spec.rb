# frozen_string_literal: true

require "spec_helper"

RSpec.describe Postscript::Model::Operators::Color do
  let(:stack) { Postscript::Source::OperandStack.new }

  def round_trip(source, operator_class, consumes, *serialized_lines)
    program = Postscript.parse(source)
    expect(program.body.last).to be_a(operator_class)
    expect(operator_class.consumes).to eq(consumes)

    expect_serialized(program, serialized_lines)
    program.body
  end

  def expect_serialized(program, lines)
    serialized = Postscript.serialize(program)
    expect(serialized).to include("#{lines.join("\n")}\n")
    expect(Postscript.serialize(Postscript.parse(serialized))).to eq(serialized)
  end

  describe "::Setcolorspace" do
    it "round-trips a named color space" do
      space, operator = round_trip("/DeviceRGB setcolorspace",
                                   described_class::Setcolorspace, 1,
                                   "/DeviceRGB", "setcolorspace")
      expect(operator.space).to be(space)
    end

    it "round-trips an Indexed color space with a hex lookup table" do
      space, operator = round_trip(
        "[/Indexed /DeviceRGB 1 <FF000000FF00>] setcolorspace",
        described_class::Setcolorspace, 1,
        "[ /Indexed /DeviceRGB 1 <FF000000FF00> ]", "setcolorspace"
      )
      expect(operator.space).to be(space)
    end
  end

  describe "::Setcolor" do
    it "round-trips color components as number literals before the operator" do
      red, green, blue, operator = round_trip("1 0 0 setcolor",
                                              described_class::Setcolor, nil,
                                              "1", "0", "0", "setcolor")
      expect([red, green, blue]).to all(be_a(Postscript::Model::Literals::Number))
      expect([red.value, green.value, blue.value]).to eq([1, 0, 0])
      expect(operator.operand_values).to be_empty
    end

    it "leaves the parse stack untouched" do
      stack.push(1).push(0).push(0)
      described_class::Setcolor.from_operands(stack)
      expect(stack.to_a).to eq([1, 0, 0])
    end
  end

  describe "::Setpattern" do
    it "round-trips pattern components and the pattern dictionary" do
      _, pattern, operator = round_trip("0.5 << /PaintType 2 >> setpattern",
                                        described_class::Setpattern, nil,
                                        "0.5", "<<", "/PaintType 2", ">>",
                                        "setpattern")
      expect(operator.pattern).to be(pattern)
    end

    it "pops only the pattern" do
      pattern = Postscript::Model::Literals::Dictionary.new({})
      stack.push(0.5).push(pattern)
      operator = described_class::Setpattern.from_operands(stack)
      expect(operator.pattern).to be(pattern)
      expect(stack.to_a).to eq([0.5])
    end
  end

  describe "::Shfill" do
    it "round-trips a shading dictionary" do
      shading, operator = round_trip("<< /ShadingType 2 >> shfill",
                                     described_class::Shfill, 1,
                                     "<<", "/ShadingType 2", ">>", "shfill")
      expect(operator.shading).to be(shading)
    end
  end

  describe "::Setgray" do
    it "pops the gray level" do
      stack.push(0.5)
      op = described_class::Setgray.from_operands(stack)
      expect(op.gray).to eq(0.5)
    end
  end

  describe "::Setrgbcolor" do
    it "pops blue, green, red in that order" do
      stack.push(0.1)  # r
      stack.push(0.2)  # g
      stack.push(0.3)  # b (top)
      op = described_class::Setrgbcolor.from_operands(stack)
      expect(op.red).to eq(0.1)
      expect(op.green).to eq(0.2)
      expect(op.blue).to eq(0.3)
    end
  end

  describe "::Setcmykcolor" do
    it "pops key, yellow, magenta, cyan in that order" do
      stack.push(0.1)
      stack.push(0.2)
      stack.push(0.3)
      stack.push(0.4)
      op = described_class::Setcmykcolor.from_operands(stack)
      expect(op.cyan).to eq(0.1)
      expect(op.magenta).to eq(0.2)
      expect(op.yellow).to eq(0.3)
      expect(op.key).to eq(0.4)
    end
  end

  describe "::Sethsbcolor" do
    it "pops brightness, saturation, hue in that order" do
      stack.push(0.1)
      stack.push(0.2)
      stack.push(0.3)
      op = described_class::Sethsbcolor.from_operands(stack)
      expect(op.hue).to eq(0.1)
      expect(op.saturation).to eq(0.2)
      expect(op.brightness).to eq(0.3)
    end
  end
end
