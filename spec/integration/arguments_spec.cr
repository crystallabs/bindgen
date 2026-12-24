require "./spec_helper"

describe "the argument translation functionality" do
  it "works" do
    build_and_run("arguments") do
      include Test

      macro check_default_arg(method, type, value)
        {% m = Test::Defaults.methods.find(&.name.stringify.== method) %}
        {{ m.args.size }}.should eq(1)
        # For debugging, dump the arguments here as string.
        # {{ m.args.stringify }}
        # {{ m.name }}

        (typeof({{ m.args.first.restriction }}) == typeof({{ type }})).should be_true
        ({{ m.args.first.default_value }}).should eq {{ value }}
      end

      it "copies default of type Int32" do
        check_default_arg("default_int32", Int32, 123)
      end

      it "copies default of enum type above Int32::MAX" do
        check_default_arg("default_large_enum", Test::Bits, Test::Bits::Everything)
      end

      it "copies default of enum type" do
        check_default_arg("default_enum", Test::Numeral, Test::Numeral::Second)
      end

      it "copies default of type Bool" do
        check_default_arg("default_true", Bool, true)
        check_default_arg("default_false", Bool, false)
      end

      it "copies default of type String" do
        check_default_arg("default_string", String, "Okay")
      end

      it "copies defaults of types whose size depends on the platform" do
        check_default_arg("default_long", LibC::Long, -5)
        check_default_arg("default_size", LibC::SizeT, 12)

        subject = Test::Defaults.new
        subject.default_long.should eq(-5)
        subject.default_size.should eq(12)
        subject.default_large_size.should be_true
      end

      it "copies the defaults of several arguments" do
        subject = Test::Defaults.new
        subject.defaults_both.should eq(12)
        subject.defaults_both(3).should eq(32)
        subject.defaults_both(3, 4).should eq(34)
      end

      it "copies a string default of a char pointer" do
        Test::Defaults.new.default_c_string.should eq('O'.ord)
      end

      it "takes nil for a char pointer defaulting to NULL" do
        Test::Defaults.new.default_null_c_string.should be_true
        Test::Defaults.new.default_null_c_string(nil).should be_true
        Test::Defaults.new.default_null_c_string("a".to_unsafe).should be_false
      end

      it "copies a floating point default exactly, if Crystal can express it" do
        Test::Defaults.new.default_pi.should be_true
        Test::Defaults.new.default_infinity(Float64::INFINITY).should be_true
      end

      it "deduces nilability of pointer type defaulting to NULL" do
        check_default_arg("nilable", Test::Defaults?, nil)
      end

      it "assigns by a setter whose further arguments have defaults" do
        subject = Test::Setters.new
        subject.font = 3
        subject.value.should eq(3)
        subject.set_font(3, "family".to_unsafe)
        subject.value.should eq(-3)
        subject.size = 4
        subject.value.should eq(8)
        subject.set_size(4, 3)
        subject.value.should eq(12)
      end

      it "leaves out methods which can't be bound" do
        names = {{ Test::Unbindable.methods.map(&.name.stringify) }}
        names.should contain("kept")
        (names & ["variadic", "member", "method", "complex"]).should be_empty
      end
    end
  end
end
