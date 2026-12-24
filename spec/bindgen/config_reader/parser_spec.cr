require "../../spec_helper"

private class MemoryLoader < Bindgen::ConfigReader::Loader
  def initialize(@files : Hash(String, String))
  end

  def load(base_file : String, dependency : String)
    key = "#{File.dirname(base_file)}/#{dependency}"
    {@files[key], key}
  end
end

class YamlThing
  include YAML::Serializable

  getter list : Array(String)?
  getter string : String
  getter recurse : YamlThing?

  def_equals_and_hash @list, @string, @recurse

  def initialize(@list, @string, @recurse = nil)
  end
end

private macro parse(content, type = YamlThing)
  {{ type }}.new(
    YAML::ParseContext.new,
    Bindgen::ConfigReader::Parser.new(
      # Using `vars` from the describe block
      evaluator: Bindgen::ConfigReader::ConditionEvaluator.new(vars),
      content: {{ content }},
      path: "root.yml",
      loader: MemoryLoader.new(files), # From the describe block
    ).parse.nodes.first,
  )
end

# Also tests InnerParser.
describe Bindgen::ConfigReader::Parser do
  # Used by `.parse`
  vars = {"foo" => "bar", "one" => "1", "version" => "1.0.0"}
  files = {} of String => String

  describe "normal yaml file" do
    it "works normally" do
      parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
        list: [one, two]
        string: three
        recurse: { list: [four], string: five }
        YAML
    end
  end

  describe "conditional feature" do
    it "accepts a branch without content" do
      parse(<<-YAML, Hash(String, String)).should eq({"string" => "one", "other" => "two"})
        string: one
        if_foo_is_bar:
          # Nothing yet
        else:
          string: WRONG
        other: two
        YAML
    end

    context "single if" do
      it "takes the branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: WRONG
          if_foo_is_bar:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "skips the branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: three
          if_foo_is_something:
            string: WRONG
          recurse: { list: [four], string: five }
          YAML
      end
    end

    context "if-else" do
      it "takes the if-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_is_bar:
            string: three
          else:
            string: WRONG
          recurse: { list: [four], string: five }
          YAML
      end

      it "skips the else-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_isnt_bar:
            string: WRONG
          else:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end
    end

    context "if-elsif-else" do
      it "takes the if-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_is_bar:
            string: three
          elsif_one_is_1:
            string: ELSIF WRONG
          else:
            string: ELSE WRONG
          recurse: { list: [four], string: five }
          YAML
      end

      it "takes the elsif-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_isnt_bar:
            string: IF WRONG
          elsif_one_is_1:
            string: three
          else:
            string: ELSE WRONG
          recurse: { list: [four], string: five }
          YAML
      end

      it "takes the else-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_isnt_bar:
            string: IF WRONG
          elsif_one_isnt_1:
            string: ELSIF WRONG
          else:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end
    end

    context "if-if-else" do
      it "takes the if-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_is_bar:
            string: EARLY WRONG
          if_foo_is_bar:
            string: three
          else:
            string: WRONG
          recurse: { list: [four], string: five }
          YAML
      end

      it "skips the else-branch" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          if_foo_is_bar:
            string: EARLY WRONG
          if_foo_isnt_bar:
            string: WRONG
          else:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end
    end

    context "versions" do
      it "newer_or" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: WRONG
          if_version_newer_or_0.9.9:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "newer_or equals" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: WRONG
          if_version_newer_or_1.0.0:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "not newer_or" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: three
          if_version_newer_or_1.0.1:
            string: WRONG
          recurse: { list: [four], string: five }
          YAML
      end

      it "older_or" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: WRONG
          if_version_older_or_1.0.1:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "older_or equals" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: WRONG
          if_version_older_or_1.0.0:
            string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "not older_or" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          list: [one, two]
          string: three
          if_version_older_or_0.9.9:
            string: WRONG
          recurse: { list: [four], string: five }
          YAML
      end
    end

    context "fails" do
      it "for elsif without if" do
        expect_raises(Bindgen::ConfigReader::Parser::Error, /elsif-branch without if-branch/) do
          parse(<<-YAML, Hash(String, String))
            foo: bar
            elsif_foo_is_bar: { }
            YAML
        end
      end

      it "for else without if" do
        expect_raises(Bindgen::ConfigReader::Parser::Error, /else-branch without if-branch/) do
          parse(<<-YAML, Hash(String, String))
            foo: bar
            else: { }
            YAML
        end
      end
    end

    it "allows for intermixed values" do
      parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
        if_foo_isnt_bar:
          string: WRONG
        list: [one, two]
        else:
          string: three
        recurse: { list: [four], string: five }
        YAML
    end
  end

  describe "dependency feature" do
    files["./some-list"] = %[{ list: [one, two] }]
    files["./some-string"] = %[{ string: three }]
    files["./recurse-1"] = <<-YAML
      list: [four]
      string: five
      recurse:
        <<: recurse-2
      YAML
    files["./recurse-2"] = <<-YAML
      list: [six]
      string: seven
      YAML
    files["./recurse-infinite"] = <<-YAML
      <<: recurse-infinite
      YAML
    files["./subdir/first"] = %[{ <<: second }]
    files["./subdir/second"] = %[{ string: three }]
    files["./deep-first"] = <<-YAML
      list: [one]
      recurse: { list: [four], string: WRONG }
      YAML
    files["./deep-second"] = <<-YAML
      list: [two]
      string: three
      recurse: { string: five }
      YAML
    files["./deep-nested"] = %[{ <<: deep-second }]
    files["./deep-list"] = %[[ one, two ]]

    describe "deep merge" do
      expected = YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five"))

      it "merges mappings recursively and concatenates sequences" do
        parse(<<-YAML).should eq(expected)
          <<+: deep-first
          <<+: deep-second
          YAML
      end

      it "merges into the keys of the mapping" do
        parse(<<-YAML).should eq(expected)
          list: [one]
          recurse: { list: [four], string: WRONG }
          <<+: deep-second
          YAML
      end

      it "merges into an earlier shallow dependency" do
        parse(<<-YAML).should eq(expected)
          <<: deep-first
          <<+: deep-second
          YAML
      end

      it "merges the dependencies of the dependency" do
        parse(<<-YAML).should eq(expected)
          <<+: deep-first
          <<+: deep-nested
          YAML
      end

      it "is overridden by later keys" do
        parse(<<-YAML).should eq(YamlThing.new(%w[two], "three", YamlThing.new(nil, "five")))
          <<+: deep-first
          <<+: deep-second
          list: [two]
          recurse: { string: five }
          YAML
      end

      it "leaves the shallow dependency shallow" do
        parse(<<-YAML).should eq(YamlThing.new(%w[two], "three", YamlThing.new(nil, "five")))
          <<: deep-first
          <<: deep-second
          YAML
      end

      it "doesn't change other mappings and sequences sharing an anchor" do
        files["./deep-anchor"] = "{ one: { a: [ 2 ], c: [ 3 ] }, three: { a: [ 4 ] } }"

        parse(<<-YAML, Hash(String, Hash(String, Array(Int32)))).should eq({
          one: &shared { a: &list [ 1 ], b: *list }
          two: *shared
          three: { <<: *shared }
          <<+: deep-anchor
          YAML
          "one"   => {"a" => [1, 2], "b" => [1], "c" => [3]},
          "two"   => {"a" => [1], "b" => [1]},
          "three" => {"a" => [1, 4], "b" => [1]},
        })
      end

      it "fails for an alias" do
        expect_raises(Bindgen::ConfigReader::Parser::Error, /needs the name of a file/) do
          parse(<<-YAML, Hash(String, String))
            foo: &foo bar
            <<+: *foo
            YAML
        end
      end

      it "fails for a dependency which isn't a mapping" do
        expect_raises(Bindgen::ConfigReader::Parser::Error, /isn't a mapping/) do
          parse(<<-YAML, Hash(String, String))
            <<+: deep-list
            YAML
        end
      end
    end

    it "embeds nothing for a file without content" do
      files["./empty"] = ""
      files["./comment"] = "# Nothing here\n"

      parse(<<-YAML, Hash(String, String)).should eq({"foo" => "bar"})
        foo: bar
        <<: empty
        <<: comment
        <<+: empty
        <<+: comment
        YAML
    end

    it "names the file of a syntax error" do
      files["./broken"] = "foo: [ 1\nbar: }"
      files["./outer"] = "<<: broken"

      expect_raises(Bindgen::ConfigReader::Parser::Error, /\AIn \.\/broken: [^\n]*\z/) do
        parse("<<: outer", Hash(String, String))
      end
    end

    describe "functionality" do
      it "injects into open mapping" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
          <<: some-list
          string: three
          recurse: { list: [four], string: five }
          YAML
      end

      it "supports recursion" do
        expected = YamlThing.new(%w[one two], "three",
          YamlThing.new(%w[four], "five",
            YamlThing.new(%w[six], "seven")
          )
        )

        parse(<<-YAML).should eq(expected)
          list: [one, two]
          string: three
          recurse:
            <<: recurse-1
          YAML
      end

      it "supports multiple injections" do
        expected = YamlThing.new(%w[one two], "three",
          YamlThing.new(%w[four], "five",
            YamlThing.new(%w[six], "seven")
          )
        )

        parse(<<-YAML).should eq(expected)
          <<: some-list
          <<: some-string
          recurse:
            <<: recurse-1
          YAML
      end

      it "supports sub-directories" do
        parse(<<-YAML).should eq(YamlThing.new(%w[one], "three"))
          list: [one]
          <<: subdir/first
          YAML
      end
    end

    describe "error behaviour" do
      it "fails if recursion is too deep" do
        expect_raises(Bindgen::ConfigReader::Parser::Error, /dependency depth/) do
          parse(<<-YAML)
            <<: recurse-infinite
            YAML
        end
      end
    end
  end

  describe "conditional with dependency feature" do
    it "works" do
      parse(<<-YAML).should eq(YamlThing.new(%w[one two], "three", YamlThing.new(%w[four], "five")))
        list: [one, two]
        if_foo_is_bar:
          <<: some-string
        recurse: { list: [four], string: five }
        YAML
    end
  end
end
