require "../spec_helper"

describe "Util" do
  describe ".template" do
    it "handles strings without any replacement" do
      Bindgen::Util.template("Foo Bar", "TEMPL").should eq("Foo Bar")
    end

    context "character expansion" do
      it "handles one" do
        Bindgen::Util.template("Foo % Bar", "TEMPL").should eq("Foo TEMPL Bar")
      end

      it "handles multiple" do
        Bindgen::Util.template("Foo % Bar %", "TEMPL").should eq("Foo TEMPL Bar TEMPL")
      end
    end

    context "environment variable expansion" do
      it "doesn't expand at all if disabled" do
        Bindgen::Util.template("Foo % {UTIL_TEST} Bar", "TEMPL", env: false).should eq("Foo TEMPL {UTIL_TEST} Bar")
      end

      it "handles one" do
        env = {"UTIL_TEST" => "Okay"}
        Bindgen::Util.template("Foo {UTIL_TEST} Bar", "TEMPL", env: env).should eq("Foo Okay Bar")
      end

      it "handles environment variable and character expansion" do
        env = {"UTIL_TEST" => "Okay"}
        Bindgen::Util.template("Foo {UTIL_TEST} % Bar", "TEMPL", env: env).should eq("Foo Okay TEMPL Bar")
      end

      it "handles multiple" do
        env = {"FIRST" => "One", "SECOND" => "Two"}
        Bindgen::Util.template("Foo {FIRST} {SECOND} Bar", "TEMPL", env: env).should eq("Foo One Two Bar")
      end

      it "handles unused default" do
        env = {"UTIL_TEST" => "Five"}
        Bindgen::Util.template("Foo {UTIL_TEST|Wrong} Bar", "TEMPL", env: env).should eq("Foo Five Bar")
      end

      it "falls back to default" do
        env = {} of String => String
        Bindgen::Util.template("Foo {UNSET|Okay} Bar", "TEMPL", env: env).should eq("Foo Okay Bar")
      end

      it "falls back to an empty default" do
        env = {} of String => String
        Bindgen::Util.template("Foo{UNSET|} Bar", "TEMPL", env: env).should eq("Foo Bar")
      end

      it "falls back to character expansion" do
        env = {} of String => String
        Bindgen::Util.template("Foo {UNSET|%} Bar", "TEMPL", env: env).should eq("Foo TEMPL Bar")
      end

      it "falls back to complex character expansion" do
        env = {} of String => String
        Bindgen::Util.template("Foo {UNSET|<%>} Bar", "TEMPL", env: env).should eq("Foo <TEMPL> Bar")
      end
    end

    it "keeps braces which aren't a variable" do
      text = %q(awk '{print $1}' ${HOME} struct Foo { }; int a[] = {1, 2}; {})
      Bindgen::Util.template(text, "X").should eq(text)
    end
  end

  describe ".format_bytes" do
    it "chooses the unit" do
      Bindgen::Util.format_bytes(0).should eq("0 B")
      Bindgen::Util.format_bytes(1023).should eq("1023 B")
      Bindgen::Util.format_bytes(5000).should eq("4.88 KiB")
      Bindgen::Util.format_bytes(3 * 1024 * 1024).should eq("3.0 MiB")
    end

    it "writes the sign" do
      Bindgen::Util.format_bytes(1536, explicit_sign: true).should eq("+1.5 KiB")
      Bindgen::Util.format_bytes(-5).should eq("-5 B")
      Bindgen::Util.format_bytes(-1536).should eq("-1.5 KiB")
    end
  end

  describe ".template_instantiation?" do
    it "detects class template instantiations" do
      Bindgen::Util.template_instantiation?("Foo<int>").should be_true
      Bindgen::Util.template_instantiation?("Foo::Bar").should be_false
    end
  end

  describe ".mangle_instantiation_name" do
    it "returns a valid identifier" do
      Bindgen::Util.mangle_instantiation_name("Foo<int>").should eq("Foo_int")
      Bindgen::Util.mangle_instantiation_name("ns::Foo<Bar<int> *>").should eq("ns_Foo_Bar_int_X")
    end

    it "distinguishes negative values" do
      Bindgen::Util.mangle_instantiation_name("Foo<int, -1>").should eq("Foo_int_Neg1")
      Bindgen::Util.mangle_instantiation_name("Foo<int, 1>").should eq("Foo_int_1")
    end
  end
end
