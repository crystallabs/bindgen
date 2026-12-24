require "../../spec_helper"

# The code of a wrapper function: just its name.
private class NameBody < Bindgen::Call::Body
  def to_code(call : Bindgen::Call, platform : Bindgen::Graph::Platform) : String
    "// #{call.name}"
  end
end

# Adds a class with a wrapper function called *function*.
private def add_class(parent, name, function)
  origin = Bindgen::Parser::Class.new(name: "#{parent.name}::#{name}")
  klass = Bindgen::Graph::Class.new(origin: origin, name: name, parent: parent)
  add_function(klass, function)
  klass
end

private def add_function(parent, name)
  void = Bindgen::Parser::Type::VOID
  origin = Bindgen::Parser::Method.build(name: name, return_type: void, arguments: [] of Bindgen::Parser::Argument, class_name: parent.name)
  method = Bindgen::Graph::Method.new(origin: origin, name: name, parent: parent)
  result = Bindgen::Call::Result.new(type: void, type_name: "void", reference: false, pointer: 0)
  method.calls[Bindgen::Graph::Platform::Cpp] = Bindgen::Call.new(
    origin: origin, name: name, arguments: [] of Bindgen::Call::Argument, result: result, body: NameBody.new,
  )
end

# Writes *root* to files in a temporary directory, and returns their content.
private def generate(root) : Hash(String, String)
  directory = File.tempname("bindgen-spec")
  Dir.mkdir(directory)

  config = Bindgen::Configuration.from_yaml <<-YAML
    module: Test
    generators:
      cpp: { output: "#{directory}/out_%.cpp", preamble: "// Preamble" }
    parser: { files: [ "foo.h" ] }
    YAML
  db = Bindgen::TypeDatabase.new(config.types, config.cookbook)
  Bindgen::Generator::Cpp.new(config, config.generators["cpp"], db).write_all(root)

  Dir.children(directory).sort!.to_h { |name| {name, File.read("#{directory}/#{name}")} }
ensure
  if directory && Dir.exists?(directory)
    Dir.each_child(directory) { |name| File.delete("#{directory}/#{name}") }
    Dir.delete(directory)
  end
end

describe Bindgen::Generator::Cpp do
  describe "multi-file output" do
    declarations = "// Preamble\n#include <foo.h>\n\n"
    header = "// Preamble\n#include \"out_bindgen_declarations.cpp\"\n\n"

    it "writes a file per class, named by its path" do
      root = Bindgen::Graph::Namespace.new("Test")
      a = Bindgen::Graph::Namespace.new("A", root)
      b = Bindgen::Graph::Namespace.new("B", root)
      add_class(add_class(a, "FooBar", "a_foo"), "Inner", "a_inner")
      add_class(b, "FooBar", "b_foo")

      generate(root).should eq({
        "out_a__foo_bar.cpp"           => "#{header}// a_foo\n",
        "out_a__foo_bar__inner.cpp"    => "#{header}// a_inner\n",
        "out_b__foo_bar.cpp"           => "#{header}// b_foo\n",
        "out_bindgen_declarations.cpp" => declarations,
      })
    end

    it "writes typedefs and constants to the shared declarations" do
      root = Bindgen::Graph::Namespace.new("Test")
      host = root.platform_specific(Bindgen::Graph::Platform::Cpp)
      db = Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp")
      origin = Bindgen::Cpp::Pass.new(db).passthrough_to_crystal(Bindgen::Parser::Type.parse("std::vector<int>"))
      Bindgen::Graph::Alias.new(origin: origin, name: "Ints", parent: host)
      Bindgen::Graph::Constant.new(value: 1, name: "one", parent: host)
      add_class(root, "Foo", "foo")

      generate(root).should eq({
        "out_bindgen_declarations.cpp" => "#{declarations}typedef std::vector<int> Ints;\nstatic int32_t one = 1;\n",
        "out_foo.cpp"                  => "#{header}// foo\n",
      })
    end

    it "writes the functions outside of a class to a file of their own" do
      root = Bindgen::Graph::Namespace.new("Test")
      add_function(root, "first")
      add_class(root, "Foo", "foo")
      add_function(root, "second")

      generate(root).should eq({
        "out_bindgen_declarations.cpp" => declarations,
        "out_bindgen_functions.cpp"    => "#{header}// first\n// second\n",
        "out_foo.cpp"                  => "#{header}// foo\n",
      })
    end
  end
end
