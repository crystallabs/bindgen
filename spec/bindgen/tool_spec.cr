require "../spec_helper"

describe Bindgen::Tool do
  it "reads the configuration again after finding paths, so conditions see the found variables" do
    ENV.delete("BINDGEN_TOOL_SPEC_DIR")
    root = "#{__DIR__}/tool"
    path = "#{root}/found.yml"

    config = Bindgen::ConfigReader.from_file(Bindgen::Configuration, path)
    config.classes.has_key?("Found").should be_false

    tool = Bindgen::Tool.new(root, config, show_stats: false, config_path: path)
    tool.run!.should eq(0)
    ENV["BINDGEN_TOOL_SPEC_DIR"]?.should eq(root)
    tool.config.classes["Found"]?.should eq("Found")
  ensure
    ENV.delete("BINDGEN_TOOL_SPEC_DIR")
  end

  it "expands the path of the project root" do
    config = Bindgen::ConfigReader.from_file(Bindgen::Configuration, "#{__DIR__}/tool/found.yml")
    Bindgen::Tool.new("some/project", config).root_path.should eq(File.expand_path("some/project"))
  end

  describe ".project_path" do
    it "leads from the generated file to the project root" do
      Bindgen::Tool.project_path("binding.cr", ".").should eq("\#{__DIR__}")
      Bindgen::Tool.project_path("./binding.cr", ".").should eq("\#{__DIR__}")
      Bindgen::Tool.project_path("src/binding.cr", ".").should eq("\#{__DIR__}/..")
      Bindgen::Tool.project_path("./src/lib//binding.cr", ".").should eq("\#{__DIR__}/../..")
      Bindgen::Tool.project_path("src/lib/%.cr", ".").should eq("\#{__DIR__}/../..")
    end

    it "supports a configuration outside of the current directory" do
      Bindgen::Tool.project_path("src/binding.cr", "config").should eq("\#{__DIR__}/../config")
      Bindgen::Tool.project_path("config/src/binding.cr", "config").should eq("\#{__DIR__}/..")
      Bindgen::Tool.project_path("/a/src/binding.cr", "/a/config").should eq("\#{__DIR__}/../config")
    end
  end
end
