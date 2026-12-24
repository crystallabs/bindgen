require "../spec_helper"
require "file_utils"

# Runs `tool.sh` with *args* in *root*, a fake installation of bindgen, from the
# directory `root/project`.  Its `bin/bindgen` prints its working directory and
# arguments, and `cmake`, `make` and `crystal` are replaced by scripts, *make* and
# *crystal* being two of them.  Returns the output, the errors, and the exit code.
private def run_tool_sh(root, *args, make = "echo made > parser", crystal = "true") : {String, String, Int32}
  FileUtils.cp("#{__DIR__}/../../tool.sh", "#{root}/tool.sh")

  {
    "path/cmake"   => "true",
    "path/make"    => make,
    "path/crystal" => crystal,
    "bin/bindgen"  => %(echo "$(basename "$PWD") $*"),
  }.each do |name, code|
    path = "#{root}/#{name}"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/bash\n#{code}\n", perm: 0o755)
  end

  output, error = IO::Memory.new, IO::Memory.new
  status = Process.run(
    "#{root}/tool.sh", args,
    env: {"PATH" => "#{root}/path:#{ENV["PATH"]}"},
    chdir: "#{root}/project",
    output: output, error: error,
  )

  {output.to_s, error.to_s, status.exit_code}
end

# Yields the directory of a fake installation, with a source of the clang tool,
# and the tool itself if it was built *built* ago.
private def with_installation(built : Time::Span?, &)
  root = File.tempname("bindgen", "tool")
  FileUtils.mkdir_p({"#{root}/clang/src", "#{root}/project"})
  File.write("#{root}/clang/src/tool.cpp", "")
  File.touch("#{root}/clang/src/tool.cpp", Time.utc - 1.hour)

  if built
    File.write("#{root}/clang/parser", "old")
    File.touch("#{root}/clang/parser", Time.utc - built)
  end

  yield root
ensure
  FileUtils.rm_rf(root) if root
end

describe "tool.sh" do
  it "builds a missing clang tool" do
    with_installation(built: nil) do |root|
      output, error, code = run_tool_sh(root, "foo.yml")
      {output, code}.should eq({"project foo.yml\n", 0})
      error.should contain("not found")
      File.read("#{root}/clang/parser").should eq("made\n")
    end
  end

  it "builds a clang tool older than its sources again" do
    with_installation(built: 2.hours) do |root|
      _, error, _ = run_tool_sh(root, "foo.yml")
      error.should contain("older than its sources")
      File.read("#{root}/clang/parser").should eq("made\n")

      _, error, _ = run_tool_sh(root, "foo.yml")
      error.should eq("")
    end
  end

  it "leaves an up to date clang tool alone" do
    with_installation(built: 1.minute) do |root|
      run_tool_sh(root, "foo.yml", make: "false").should eq({"project foo.yml\n", "", 0})
      File.read("#{root}/clang/parser").should eq("old")
    end
  end

  it "drops the CMake cache of another directory" do
    with_installation(built: 2.hours) do |root|
      cache = "#{root}/clang/CMakeCache.txt"
      File.write(cache, "CMAKE_HOME_DIRECTORY:INTERNAL=#{File.realpath(root)}/clang\n")
      run_tool_sh(root, "foo.yml", make: "false")
      File.exists?(cache).should be_true

      File.write(cache, "CMAKE_HOME_DIRECTORY:INTERNAL=/elsewhere/clang\n")
      run_tool_sh(root, "foo.yml", make: "false")
      File.exists?(cache).should be_false
    end
  end

  it "builds bindgen again after it was moved" do
    with_installation(built: 1.minute) do |root|
      run_tool_sh(root, "foo.yml", crystal: "false")[2].should eq(0)

      File.write("#{root}/bin/.built_in", "/elsewhere\n")
      run_tool_sh(root, "foo.yml", crystal: "false")[2].should eq(1)

      output, error, _ = run_tool_sh(root, "foo.yml")
      output.should eq("project foo.yml\n")
      error.should contain("Building bin/bindgen")
      File.read("#{root}/bin/.built_in").should eq("#{File.realpath(root)}\n")
    end
  end

  it "goes on with the outdated clang tool if it can't be built" do
    with_installation(built: 2.hours) do |root|
      output, error, code = run_tool_sh(root, "foo.yml", make: "false")
      {output, code}.should eq({"project foo.yml\n", 0})
      error.should contain("Going on with the outdated clang/parser")
    end
  end

  it "fails without a clang tool" do
    with_installation(built: nil) do |root|
      output, error, code = run_tool_sh(root, "foo.yml", make: "false")
      {output, code}.should eq({"", 1})
      error.should contain("requires a full installation of Clang")
    end
  end

  it "passes a relative --chdir on from the directory of the user" do
    with_installation(built: 1.minute) do |root|
      output, _, _ = run_tool_sh(root, "--chdir", "sub dir", "foo.yml")
      output.should eq("project --chdir sub dir foo.yml\n")
    end
  end
end
