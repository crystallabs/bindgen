require "../../spec_helper"

private def runner(includes = "[]", enums = [] of String, macros = [] of String, binary = "parser")
  config = Bindgen::Parser::Configuration.from_yaml("{ files: [ foo.hpp ], includes: #{includes}, binary: #{binary} }")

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

    it "leaves out an include path which is empty" do
      arguments = shell_arguments(runner(includes: %([ "{BINDGEN_SPEC_UNSET}", "%/include" ])))
      arguments.select(&.starts_with?("-I")).should eq(["-I/my project/include"])
    end
  end

  describe "#run" do
    it "deletes the temporary input file" do
      input = runner(binary: "/bin/echo").run.split(' ').first
      File.basename(input).should contain("bindgen")
      File.exists?(input).should be_false
    end
  end
end
