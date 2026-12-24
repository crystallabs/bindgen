require "./spec_helper"

describe "copied structure functionality" do
  it "works" do
    build_and_run("copy_structs") do
      def instance_var_names(type : T) forall T
        {{ T.instance_vars.map(&.stringify) }}
      end

      # internal compiler error prevents this from working (#9744)
      def union_like?(_x : T) forall T
        #        {% begin %}
        #          {% for var in T.instance_vars %}
        #            offsetof({{ T }}, @{{ var }})
        #            p sizeof(typeof({{ T }}.new.{{ var }}))
        #          {% end %}

        #          {{ T.struct? }} &&
        #            {% for var in T.instance_vars %}
        #              offsetof({{ T }}, @{{ var }}) == 0 &&
        #              sizeof(typeof({{ T }}.new.{{ var }})) <= sizeof({{ T }}) &&
        #            {% end %}
        true
        #        {% end %}
      end

      context "core functionality" do
        it "supports structs" do
          subject = Test::Binding::Point.new
          instance_var_names(subject).should eq(%w[x y]) # ignores `dimensions`
          subject.x.should be_a(Int32)
          subject.y.should be_a(Int32)
        end

        it "supports members of other copied structs" do
          subject = Test::Binding::Line.new
          instance_var_names(subject).should eq(%w[v1 v2])
          subject.v1.should be_a(Test::Binding::Point)
          subject.v2.should be_a(Test::Binding::Point)
        end

        it "supports pointers to other copied structs" do
          subject = Test::Binding::PolyLine.new
          subject.line.should be_a(Pointer(Test::Binding::Line))
          subject.before.should be_a(Pointer(Test::Binding::PolyLine))
          subject.after.should be_a(Pointer(Test::Binding::PolyLine))
        end

        it "supports pointers to converted types as raw pointers" do
          subject = Test::Binding::StringPointer.new
          subject.name.should be_a(Pointer(Void))
          subject.point.should be_a(Pointer(Test::Binding::Point))
          subject.names.should be_a(StaticArray(Pointer(Void), 2))
        end

        it "supports unions" do
          subject = Test::Binding::PlainUnion.new
          instance_var_names(subject).should eq(%w[x y])
          union_like?(subject).should be_true
        end
      end

      context "nested types" do
        it "supports nested structs" do
          subject = Test::Binding::Nested.new
          subject.c.should be_a(Test::Binding::Nested_Inner2)
          instance_var_names(subject.c).should eq(%w[b])

          subject = Test::Binding::Nested_Inner.new
          instance_var_names(subject).should eq(%w[a])
        end

        it "supports nested unions" do
          subject = Test::Binding::NestedUnion.new
          instance_var_names(subject).should eq(%w[u c d])
          union_like?(subject).should be_true
          instance_var_names(subject.u).should eq(%w[a b])
          union_like?(subject.u).should be_true
        end

        it "supports nested anonymous structs" do
          subject = Test::Binding::Anonymous.new
          instance_var_names(subject).should eq(%w[x0 p0 p2])
          instance_var_names(subject.p0).should eq(%w[x1])
          instance_var_names(subject.p2).should eq(%w[x2 p1])
          instance_var_names(subject.p2.p1).should eq(%w[x3])
        end

        it "ignores inlined anonymous structs" do
          {{ Test::Binding.has_constant?("Anonymous_Unnamed0") }}.should be_false
          {{ Test::Binding.has_constant?("Anonymous_Unnamed0_Unnamed0") }}.should be_false
          {{ Test::Binding.has_constant?("Anonymous_Unnamed1_Unnamed0") }}.should be_false
          {{ Test::Binding.has_constant?("NestedUnion_Unnamed1") }}.should be_false
        end

        it "ignores anonymous structs inside wrapped classes" do
          {{ Test::Binding.has_constant?("Wrapped_Unnamed0") }}.should be_false
        end

        it "does not inline anonymous union members inside a struct" do
          subject = Test::Binding::UnionInStruct.new
          instance_var_names(subject).includes?("c").should be_false
          instance_var_names(subject).includes?("d").should be_false
        end

        it "does not inline anonymous struct members inside a union" do
          subject = Test::Binding::StructInUnion.new
          instance_var_names(subject).includes?("c").should be_false
          instance_var_names(subject).includes?("d").should be_false
        end
      end

      context "pointers to types which aren't copied" do
        it "copies an array of them" do
          sizeof(Test::Binding::PointerArray).should eq(Test::Funcs.pointer_array_size)
          Test::Funcs.pointer_array.after.should eq(7)
        end

        it "copies pointers to functions" do
          sizeof(Test::Binding::FunctionPointers).should eq(Test::Funcs.pointer_functions_size)
          subject = Test::Funcs.pointer_functions
          subject.after.should eq(8)
          subject.table[0].null?.should be_true
          subject.table[1].should eq(subject.callback.pointer)
          subject.callback.call(21).should eq(42)
        end
      end

      context "padded structures" do
        it "lays them out like C++" do
          sizeof(Test::Binding::PaddedInline).should eq(Test::Funcs.padded_inline_size)
          sizeof(Test::Binding::PaddedMember).should eq(Test::Funcs.padded_member_size)
          sizeof(Test::Binding::PaddedEnd).should eq(Test::Funcs.padded_end_size)
        end

        it "returns them by value" do
          inlined = Test::Funcs.padded_inline
          {inlined.a, inlined.b, inlined.c, inlined.d}.should eq({1, 2, 3, 4})

          member = Test::Funcs.padded_member
          {member.a, member.b}.should eq({1, 2})
        end
      end

      context "packed structures" do
        it "lays them out like C++" do
          sizeof(Test::Binding::Packed).should eq(Test::Funcs.packed_size)
          offsetof(Test::Binding::Packed, @i).should eq(Test::Funcs.packed_offset_i)
          offsetof(Test::Binding::Packed, @p).should eq(Test::Funcs.packed_offset_p)
          sizeof(Test::Binding::PackedMember).should eq(Test::Funcs.packed_member_size)
          sizeof(Test::Binding::PackedLast).should eq(Test::Funcs.packed_last_size)
        end

        it "passes them by value" do
          subject = Test::Binding::Packed.new
          subject.c = 1u8
          subject.i = 20
          subject.p = Test::Binding::PlainPoint.new(x: 300, y: 4000)
          Test::Funcs.packed_sum(subject).should eq(4321)
        end

        it "does not inline anonymous members of another packing" do
          subject = Test::Binding::PackedMember.new
          instance_var_names(subject).includes?("d").should be_false
        end
      end
    end
  end
end
