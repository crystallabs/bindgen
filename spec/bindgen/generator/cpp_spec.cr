require "../../spec_helper"

# Adds a class writing a line of C++ code.
private def add_class(parent, name, line)
  origin = Bindgen::Parser::Class.new(name: "#{parent.name}::#{name}")
  klass = Bindgen::Graph::Class.new(origin: origin, name: name, parent: parent)
  add_code(klass, line)
end

private def add_code(parent, line)
  host = parent.platform_specific(Bindgen::Graph::Platform::Cpp)
  Bindgen::Graph::Constant.new(value: 1, name: line, parent: host)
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
  describe "output split among multiple files" do
    header = "// Preamble\n#include <foo.h>\n\n"

    it "writes one file per class name" do
      root = Bindgen::Graph::Namespace.new("Test")
      a = Bindgen::Graph::Namespace.new("A", root)
      b = Bindgen::Graph::Namespace.new("B", root)
      add_class(a, "FooBar", "a_foo")
      add_class(a, "Other", "a_other")
      add_class(b, "FooBar", "b_foo")

      generate(root).should eq({
        "out_foo_bar.cpp" => "#{header}static int32_t a_foo = 1;\nstatic int32_t b_foo = 1;\n",
        "out_other.cpp"   => "#{header}static int32_t a_other = 1;\n",
      })
    end

    it "writes the typedefs to each file" do
      root = Bindgen::Graph::Namespace.new("Test")
      host = root.platform_specific(Bindgen::Graph::Platform::Cpp)
      db = Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp")
      origin = Bindgen::Cpp::Pass.new(db).passthrough_to_crystal(Bindgen::Parser::Type.parse("std::vector<int>"))
      Bindgen::Graph::Alias.new(origin: origin, name: "Ints", parent: host)
      add_class(root, "Foo", "foo")

      generate(root).should eq({
        "out_foo.cpp" => "#{header}typedef std::vector<int> Ints;\nstatic int32_t foo = 1;\n",
      })
    end

    it "writes what's outside of a class to a file called like the module" do
      root = Bindgen::Graph::Namespace.new("Test")
      add_code(root, "function")
      add_class(root, "Foo", "foo")

      generate(root).should eq({
        "out_foo.cpp"  => "#{header}static int32_t foo = 1;\n",
        "out_test.cpp" => "#{header}static int32_t function = 1;\n",
      })
    end
  end
end
