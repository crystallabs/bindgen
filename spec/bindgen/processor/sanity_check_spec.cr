require "../../spec_helper"

# Does the check reject a class with one method `each` for each of the
# *argument_lists*?  The arguments are given as their kind and C++ type.
private def ambiguous?(*argument_lists) : Bool
  config = Bindgen::Configuration.from_yaml <<-YAML
    module: Foo
    generators: { }
    parser: { files: [ "foo.h" ] }
    YAML

  db = Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp")
  root = Bindgen::Graph::Namespace.new("ROOT")
  pass = Bindgen::Crystal::Pass.new(db)
  void = Bindgen::Parser::Type::VOID
  klass = Bindgen::Graph::Class.new(
    origin: Bindgen::Parser::Class.new(name: "Foo", byte_size: 1),
    name: "Foo",
    parent: root,
  )

  argument_lists.each do |list|
    origin = Bindgen::Parser::Method.new(
      name: "each",
      class_name: "Foo",
      arguments: [] of Bindgen::Parser::Argument,
      return_type: void,
    )

    arguments = list.map_with_index do |(kind, cpp_type), index|
      type = Bindgen::Parser::Type.parse(cpp_type)
      name = "arg#{index}"

      case kind
      when :block then Bindgen::Call::ProcArgument.new(type, cpp_type, name, name, block: true)
      when :type  then Bindgen::Call::TypeArgument.new(type, cpp_type, name, name)
      else             Bindgen::Call::Argument.new(type, cpp_type, name, name)
      end
    end

    method = Bindgen::Graph::Method.new(origin: origin, name: "each", parent: klass)
    method.calls[Bindgen::Graph::Platform::Crystal] = Bindgen::Call.new(
      name: "each",
      result: pass.to_wrapper(void),
      arguments: arguments.map(&.as(Bindgen::Call::Argument)),
      body: Bindgen::Call::EmptyBody.new,
      origin: origin,
    )
  end

  Bindgen::Processor::SanityCheck.new(config, db).process(root, Bindgen::Parser::Document.new)
  false
rescue Bindgen::Tool::ExitError
  true
end

describe Bindgen::Processor::SanityCheck do
  describe "OPERATOR_METHOD_NAME_RX" do
    it "accepts the operators Crystal shares with C++" do
      %w[+ - * / % & | ^ ~ << >> == != < > <= >= <=> []].each do |name|
        Bindgen::Processor::SanityCheck::OPERATOR_METHOD_NAME_RX.matches?(name).should be_true
      end
    end

    it "rejects those only C++ has" do
      ["->", "->*", ",", "&&", "||", "+=", "++", "<=>=", "<<<"].each do |name|
        Bindgen::Processor::SanityCheck::OPERATOR_METHOD_NAME_RX.matches?(name).should be_false
      end
    end
  end

  describe "ambiguous calls" do
    it "rejects methods told apart by nothing but the type of the block" do
      ambiguous?([{:block, "int"}], [{:block, "bool"}]).should be_true
      ambiguous?([{:value, "int"}, {:block, "int"}], [{:value, "int"}, {:block, "bool"}]).should be_true
    end

    it "accepts methods told apart by another argument" do
      ambiguous?([{:value, "int"}, {:block, "int"}], [{:value, "bool"}, {:block, "int"}]).should be_false
      ambiguous?([{:type, "int"}, {:block, "int"}], [{:type, "bool"}, {:block, "bool"}]).should be_false
      ambiguous?([{:block, "int"}], [{:value, "int"}]).should be_false
    end

    it "tells a type from a value of it" do
      ambiguous?([{:type, "int"}, {:block, "int"}], [{:value, "int"}, {:block, "int"}]).should be_false
      ambiguous?([{:type, "int"}], [{:type, "int"}]).should be_true
    end
  end
end
