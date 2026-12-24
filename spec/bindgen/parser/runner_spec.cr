require "../../spec_helper"

private def runner(includes = "[]", enums = [] of String, macros = [] of String)
  config = Bindgen::Parser::Configuration.from_yaml("{ files: [ foo.hpp ], includes: #{includes} }")

  Bindgen::Parser::Runner.new(
    classes: ["Foo<int>"],
    enums: enums,
    macros: macros,
    functions: [] of String,
    config: config,
    project_root: "/my project",
  )
end

# The arguments as the program run by the shell gets them.
private def shell_arguments(runner)
  `printf '%s\\n' #{runner.arguments("/tmp/input").join(' ')}`.lines
end

describe Bindgen::Parser::Runner do
  describe "#arguments" do
    it "quotes names and paths for the shell" do
      arguments = shell_arguments(runner(
        includes: %([ "%/include" ]),
        enums: ["Foo<int>::Kind"],
        macros: ["^FOO_(\\w+)$", "BAR"],
      ))

      arguments[0..4].should eq(["/tmp/input", "-c", "Foo<int>", "-e", "Foo<int>::Kind"])
      arguments[5..8].should eq(["-m", "^FOO_(\\w+)$|BAR", "-f", ""])
      arguments.last.should eq("-I/my project/include")
    end
  end
end
