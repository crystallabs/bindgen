require "../../spec_helper"

private def argument(cpp_type, type_name, default, pointer = 0)
  Bindgen::Call::Argument.new(
    type: Bindgen::Parser::Type.parse(cpp_type),
    type_name: type_name,
    name: "arg",
    call: "arg",
    pointer: pointer,
    default_value: default,
  )
end

describe Bindgen::Crystal::Format do
  db = Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp")
  subject = Bindgen::Crystal::Format.new(db)

  describe "#argument_list" do
    it "writes default values" do
      subject.argument_list([argument("int", "Int32", 1i64)]).should eq("arg : Int32 = 1")
      subject.argument_list([argument("long", "LibC::Long", 1i64)]).should eq("arg : LibC::Long = 1")
      subject.argument_list([argument("int *", "Int32", true, pointer: 1)]).should eq("arg : Int32* = nil")
      subject.argument_list([argument("char *", "UInt8", "a", pointer: 1)]).should eq(%[arg : UInt8* = "a".to_unsafe])
    end

    it "requires the arguments before one whose default can't be expressed" do
      optional = argument("int", "Int32", 1i64)
      inexpressible = argument("Unknown", "Unknown", 1i64)

      subject.argument_list([optional, inexpressible, optional])
        .should eq("arg : Int32, arg : Unknown, arg : Int32 = 1")
    end
  end

  describe "#number_literal" do
    it "adds the suffix of the type" do
      subject.number_literal("Int32", 5u64).should eq("5")
      subject.number_literal("UInt8", 5u64).should eq("5u8")
      subject.number_literal("Float32", 0.5).should eq("0.5f32")
      subject.number_literal("UInt8", -1i64).should eq("255u8")
    end

    it "converts a value outside of Int32 to a LibC type" do
      subject.number_literal("LibC::ULong", UInt64::MAX).should eq("LibC::ULong.new(18446744073709551615_u64)")
      subject.number_literal("LibC::Long", -5_000_000_000i64).should eq("LibC::Long.new(-5000000000_i64)")
    end

    it "returns nil for an unknown type" do
      subject.number_literal("Foo", 5u64).should be_nil
    end
  end
end
