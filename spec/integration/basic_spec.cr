require "./spec_helper"

describe "a basic C++ wrapper" do
  it "works" do
    build_and_run("basic") do
      context "core functionality" do
        it "supports static methods" do
          Test::AdderWrap.sum(4, 5).should eq(9)
        end

        it "supports member methods" do
          Test::AdderWrap.new(4).sum(5).should eq(9)
        end

        it "supports copy constructors" do
          original = Test::Copyable.new(1)
          copy = Test::Copyable.new(original)
          copy.value.should eq(2)
          copy.value = 5
          original.value.should eq(1)
        end

        it "supports assignment operators" do
          target = Test::Copyable.new(1)
          target.assign!(Test::Copyable.new(3)).value.should eq(13)
          target.value.should eq(13)
        end

        it "doesn't wrap constructors of undestructible classes" do
          Test::Undestructible.value.should eq(7)
          # Only `#initialize(unwrap)`
          {{ Test::Undestructible.methods.select(&.name.== "initialize").size }}.should eq(1)
        end

        it "supports conversion operators" do
          Test::Copyable.new(7).to_int.should eq(7)
          Test::Copyable.new(0).to_bool.should be_false
          Test::Copyable.new(7).to_std_string.should eq("7")
          Test::Copyable.new(7).to_units_meters.count.should eq(7)
        end

        it "defaults a nullptr pointer argument to nil" do
          Test::Flags.new.flagged.should eq(0)
          flag = false
          Test::Flags.new.flagged(pointerof(flag)).should eq(1)
          flag.should be_true
        end

        it "names a deduced auto return type" do
          Test::Deduced.new.number.should eq(9)
          Test::Deduced.new.inner.v.should eq(4)
          Test::Deduced.new.inner_ref.v.should eq(6)
          Test::Deduced.new.inner_ptr.v.should eq(6)
        end

        it "drops an operator Crystal can't name" do
          Test::Arrow.new.ok.should eq(1)
          Test::Arrow.new.responds_to?(:deref).should be_false
        end

        it "renames a parameter named like a keyword" do
          Test::Params.keep(2, 3).should eq(5)
          Test::Params.more(1, 2, 3).should eq(6)
        end

        it "tells arguments apart whose names are the same in Crystal" do
          Test::Params.alike(1, 2, 3, 4).should eq(1234)
          Test::Params.alike(x: 1, x_: 2, foo_bar: 3, foo_bar_: 4).should eq(1234)
        end

        it "wraps a friend operator taking the class by value" do
          (Test::ValueOps.new(3) == Test::ValueOps.new(3)).should be_true
          (Test::ValueOps.new(3) == Test::ValueOps.new(4)).should be_false
          (Test::ValueOps.new(3) + 4).should eq(7)
        end

        it "skips a deleted operator" do
          {{ Test::DeletedOps.methods.map(&.name.stringify) }}.should_not contain("==")
        end

        it "skips a templated friend operator" do
          Test::Stream.new.count.should eq(0)
        end

        it "gives a value struct property methods" do
          pixel = Test::Pixel.new
          pixel.x = 3
          pixel.y = 4
          pixel.x.should eq(3)
          pixel.y.should eq(4)
          other = Test::Pixel2.new
          other.x = 7
          other.x.should eq(7)
        end

        it "reaches a nested enum of a class wrapped under its C++ name" do
          Test::Mode.pick(Test::Mode::Kind::Slow).should eq(1)
        end

        it "drops a nullptr_t overload" do
          Test::NullSink.new.take(3).should eq(3)
        end

        it "wraps a class named like a glue class" do
          Test::Mutex.new.lock.should eq(1)
        end

        it "drops a method colliding with another's Crystal signature" do
          Test::Lockable.new.try_lock.should eq(1)
          Test::Lockable.new.try_acquire.should eq(1)
          Test::Lockable.new.try_acquire(3).should eq(3)
        end

        it "resolves a typedef through a typedef with rules" do
          Test::Timing.new.wait.should eq(250)
          Test::Timing.new.twice(4).should eq(8)
        end

        it "prefixes a method named like a reserved Crystal method" do
          init = Test::Init.new
          init.check.should be_false
          init.cpp_initialize
          init.check.should be_true
        end

        it "wraps the character types" do
          subject = Test::Builtins.new
          subject.next16.should eq('b'.ord)
          subject.next32(0x1F600_u32).should eq(0x1F601)
          subject.next_wide(5).should eq(6)
        end

        it "drops methods using a type Crystal has no counterpart for" do
          names = {{ Test::Builtins.methods.map(&.name.stringify) }}
          names.should contain("kept")
          {"dropped", "dropped=", "long_double", "take_long_double"}.each do |name|
            names.should_not contain(name)
          end
        end

        it "keeps the prefix of a name which isn't one without it" do
          subject = Test::Names.new
          subject.get_2d.should eq(2)
          subject.is_3d?.should be_true
          subject.set_2d(1)
        end

        it "prefixes a method named like a pseudo-method" do
          subject = Test::Names.new
          subject.cpp_nil?.should be_true
          subject.cpp_as.should eq(1)
          subject.cpp_as = 2
          subject.cpp_as.should eq(2)
          subject.cpp_initialize.should be_true
        end

        it "supports conversion operators to types of several words" do
          subject = Test::Names.new
          subject.to_unsigned_int.should eq(5)
          subject.to_long_long.should eq(6)
        end

        it "converts the result of an operator as a whole" do
          (Test::Clock.new - Test::Clock.new).should eq(1500)
        end

        it "supports member operator overloading" do
          subject = Test::Ops.new

          (subject + 1).should eq(1)
          (subject - 2).should eq(4)
          (subject * 3).should eq(9)
          (subject / 4).should eq(16)
          (subject % 5).should eq(25)
          (subject & 6).should eq(36)
          (subject | 7).should eq(49)
          (subject ^ 8).should eq(64)
          (subject << 9).should eq(81)
          (subject >> 10).should eq(100)
          subject.and(11).should eq(121)
          subject.or(12).should eq(144)
          (subject == 13).should eq(169)
          (subject != 14).should eq(196)
          (subject < 15).should eq(225)
          (subject > 16).should eq(256)
          (subject <= 17).should eq(289)
          (subject >= 18).should eq(324)
          subject[19].should eq(361)

          subject.add!(1).should eq(101)
          subject.sub!(2).should eq(204)
          subject.mul!(3).should eq(309)
          subject.div!(4).should eq(416)
          subject.mod!(5).should eq(525)
          subject.bit_and!(6).should eq(636)
          subject.bit_or!(7).should eq(749)
          subject.bit_xor!(8).should eq(864)
          subject.lshift!(9).should eq(981)
          subject.rshift!(10).should eq(1100)

          (+subject).should eq(10001)
          (-subject).should eq(10002)
          subject.deref.should eq(10003)
          (~subject).should eq(10004)
          subject.not.should eq(10005)
          subject.succ!.should eq(10006)
          subject.pred!.should eq(10007)
          subject.post_succ!.should eq(10008)
          subject.post_pred!.should eq(10009)

          subject.call.should eq(20001)
          subject.call(0).should eq(20002)
          subject.call(0, 0).should eq(20003)
          subject.call(false).should eq(20004)
        end

        it "supports non-member operator overloading" do
          subject = Test::FreeOps.new

          (subject + 1).should eq(1)
          (subject - 2).should eq(4)
          (subject * 3).should eq(9)
          (subject / 4).should eq(16)
          (subject % 5).should eq(25)
          (subject & 6).should eq(36)
          (subject | 7).should eq(49)
          (subject ^ 8).should eq(64)
          (subject << 9).should eq(81)
          (subject >> 10).should eq(100)
          subject.and(11).should eq(121)
          subject.or(12).should eq(144)
          (subject == 13).should eq(169)
          (subject != 14).should eq(196)
          (subject < 15).should eq(225)
          (subject > 16).should eq(256)
          (subject <= 17).should eq(289)
          (subject >= 18).should eq(324)

          subject.add!(1).should eq(101)
          subject.sub!(2).should eq(204)
          subject.mul!(3).should eq(309)
          subject.div!(4).should eq(416)
          subject.mod!(5).should eq(525)
          subject.bit_and!(6).should eq(636)
          subject.bit_or!(7).should eq(749)
          subject.bit_xor!(8).should eq(864)
          subject.lshift!(9).should eq(981)
          subject.rshift!(10).should eq(1100)

          (+subject).should eq(10001)
          (-subject).should eq(10002)
          subject.deref.should eq(10003)
          (~subject).should eq(10004)
          subject.not.should eq(10005)
          subject.succ!.should eq(10006)
          subject.pred!.should eq(10007)
          subject.post_succ!.should eq(10008)
          subject.post_pred!.should eq(10009)
        end
      end

      context "argument-less default constructor" do
        it "is generated if class is default-constructible" do
          {{
            Test::ImplicitConstructor.methods.any? do |m|
              m.name == "initialize" && m.args.empty?
            end
          }}.should be_true
        end

        it "is omitted if class is not default-constructible" do
          {{
            Test::PrivateConstructor.methods.any? do |m|
              m.name == "initialize" && m.args.empty?
            end
          }}.should be_false
          {{
            Test::DeletedConstructor.methods.any? do |m|
              m.name == "initialize" && m.args.empty?
            end
          }}.should be_false
        end
      end

      context "crystal wrapper features" do
        it "adds `#initialize(unwrap: Binding::T*)`" do
          {{
            Test::AdderWrap.methods.any? do |m|
              m.name == "initialize" && \
                 m.args.size == 1 && \
                 m.args.any? do |a|
                  a.name.stringify == "unwrap"
                end
            end
          }}.should be_true
        end

        it "adds `#initialize(*, ...)` for aggregate types" do
          {{
            Test::Aggregate.methods.any? do |m|
              m.name == "initialize" && \
                 m.splat_index == 0 && \
                 m.args.map(&.name.stringify) == ["", "x", "y", "z"]
            end
          }}.should be_true
        end

        it "initializes aggregate types" do
          subject = Test::Aggregate.new(x: 4, y: 1.5, z: true)
          subject.x.should eq(4)
          subject.y.should eq(1.5)
          subject.z.should be_true
        end

        it "adds no aggregate constructor if a constructor is declared" do
          {{
            Test::DefaultedConstructor.methods.any? do |m|
              m.name == "initialize" && m.splat_index == 0
            end
          }}.should be_false

          Test::DefaultedConstructor.new.should be_a(Test::DefaultedConstructor)
        end

        it "initializes aggregate types which can't be moved" do
          subject = Test::NonMovableAggregate.new(x: 4, counter: 5)
          subject.x.should eq(4)
          subject.counter.should eq(5)
          subject.sum.should eq(9)
        end
      end

      context "method filtering" do
        methods = {{ Test::AdderWrap.methods.map(&.name.stringify) }}
        it "removes argument value type" do
          methods.includes?("ignoreByArgument").should be_false
        end

        it "removes all overloads of a name" do
          methods.includes?("ignore_by_name").should be_false
        end

        it "removes the overload of a signature" do
          {{ Test::AdderWrap.methods.select(&.name.== "ignore_by_signature").map(&.args.size) }}.should eq([1])
          Test::AdderWrap.new(1).ignore_by_signature(3).should eq(3)
        end

        it "removes the overloads matching a regular expression" do
          {{ Test::AdderWrap.methods.select(&.name.== "ignore_by_regex").map(&.args.size) }}.should eq([1])
          Test::AdderWrap.new(1).ignore_by_regex(3).should eq(3)
        end
      end

      context "copy structure" do
        it "supports normal members" do
          Test::Binding::PlainStruct.new.x.should be_a(Int32)
          Test::Binding::PlainStruct.new.xp.should be_a(Pointer(Int32))
          Test::Binding::PlainStruct.new.vp.should be_a(Pointer(Void))
          Test::Binding::PlainStruct.new.vpp.should be_a(Pointer(Pointer(Void)))
        end

        it "supports array members" do
          Test::Binding::PlainStruct.new.y.should be_a(StaticArray(Int32, 4))
          Test::Binding::PlainStruct.new.yp.should be_a(StaticArray(Pointer(Int32), 6))
          Test::Binding::PlainStruct.new.z.should be_a(StaticArray(StaticArray(Int32, 16), 8))
        end
      end

      context "declared methods" do
        it "binds the instantiations of template members" do
          subject = Test::Declared.new
          subject.ready?.should be_false
          subject.other.should be_nil
          other = Test::Declared.new
          subject.other = other
          subject.ready?.should be_true
          subject.other.as(Test::Declared).to_unsafe.should eq(other.to_unsafe)
          subject.scaled(1.5).should eq(3.0)
          subject.scaled(1.5, 4).should eq(6.0)
          Test::Declared.twice(21).should eq(42)
        end
      end

      context "type decay matching" do
        it "supports specialized matching" do
          subject = Test::TypeConversion.new
          # `char *greet(const char *)` to `greet(String) : String`
          subject.greet("User").should eq("Hello User!")
        end

        it "supports base-type matching" do
          subject = Test::TypeConversion.new
          subject.next(5u8).should eq(6u8)
        end

        it "returns a void pointer" do
          subject = Test::TypeConversion.new
          subject.void_pointer.address.should eq(0x11223344)
        end

        it "passes a const void pointer as a Void*" do
          subject = Test::TypeConversion.new
          typeof(subject.const_void_pointer).should eq(Pointer(Void))
          subject.const_void_pointer.address.should eq(0x11223344)
          subject.address_of(subject.const_void_pointer).should eq(0x11223344)
        end

        it "evaluates code once in templates using it twice" do
          subject = Test::TypeConversion.new
          subject.counted.should eq(11 * 11)
          subject.counted_call_count.should eq(1)
          subject.take_counted(3).should eq((3 + 3) + (3 + 3))
        end
      end
    end
  end
end
