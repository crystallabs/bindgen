require "./spec_helper"

describe "a configuration of class hierarchies" do
  it "works" do
    build_and_run("hierarchies") do
      class HidingOverride < Test::OverloadHiding
        def over(x : Float64) : Int32
          super + 100
        end
      end

      class MoreOverride < Test::HookMore
        def hook(x : Int32) : Int32
          super + 41
        end
      end

      class MostOverride < Test::HookMost
        def hook(x : Int32) : Int32
          super + 51
        end
      end

      class PrivateOverloadOverride < Test::PrivateOverload
        def value : Int32
          42
        end
      end

      class TemplateOverride < Test::IntTemplate
        def twice(value : Int32) : Int32
          super + 1
        end
      end

      class ReaderOverride < Test::PointReader
        def reference(point : Test::CopiedPoint) : Int32
          point.y
        end

        def pointer(point : Test::CopiedPoint) : Int32
          point.y + 1
        end

        def value(point : Test::CopiedPoint) : Int32
          point.y + 2
        end
      end

      class EntryOverride < Test::EntrySubList
        def outer(entry : Test::Entry) : Int32
          super + 5
        end
      end

      it "calls the first of several inherited methods of the same name" do
        both = Test::SizeBoth.new
        both.size.should eq(1)
        both.first.should eq(11)
        both.second.should eq(22)
      end

      it "keeps renamed methods and free functions of a further base" do
        both = Test::SendBoth.new
        both.transmit.should eq(23)
        both.hash_of(1).should eq(25)
      end

      it "calls an inherited overload the class hides" do
        hiding = Test::OverloadHiding.new
        hiding.over(1).should eq(10)
        hiding.over(2.5).should eq(2)
        Test::OverloadBase.call_double(hiding).should eq(2)

        override = HidingOverride.new
        override.over(2.5).should eq(102)
        Test::OverloadBase.call_double(override).should eq(102)
        Test::OverloadBase.call_int(override).should eq(10)
      end

      it "calls a method inherited twice" do
        Test::DiamondBottom.new.kind.should eq(1)
      end

      it "overrides the methods of a further base in all sub-classes" do
        Test::HookMore.new.call_hook.should eq(1)
        MoreOverride.new.call_hook.should eq(42)
        MostOverride.new.call_hook.should eq(52)
      end

      it "overrides a method next to a private const overload" do
        override = PrivateOverloadOverride.new
        override.call.should eq(42)
        override.call_const.should eq(1)
      end

      it "wraps abstract classes which can't be implemented in Crystal" do
        Test::PrivatePureImpl.make.run.should eq(7)
        {{ Test::PurePair.has_method?("value") }}.should be_true
        {{ Test::OfUnwrappedPure.has_method?("shown") }}.should be_true
      end

      it "tells nested sub-classes of the same name apart" do
        tree = Test::ItemBase.make(true)
        list = Test::ItemBase.make(false)
        tree.should be_a(Test::ItemTree::Item)
        list.should be_a(Test::ItemList::Item)
        tree.to?(Test::ItemList::Item).should be_nil
        list.to?(Test::ItemList::Item).try(&.row).should eq(2)
      end

      it "qualifies the names of the conversions to bases of the same name" do
        both = Test::ItemOfBoth.new
        both.as_left_part.left.should eq(1)
        both.as_right_part.right.should eq(2)
      end

      it "renames the overrides of a renamed method" do
        Test::RenamedPure.make.lift.should eq(9)
        Test::RenamedImpl.new.lift.should eq(9)
        {{ Test::RenamedImpl.has_method?("raise") }}.should be_false
      end

      it "constructs nested classes" do
        Test::NestingClass::Pair.new(x: 1, y: 2).y.should eq(2)
        Test::NestingClass::Preset.new.value.should eq(4)
      end

      it "wraps a class whose base isn't" do
        Test::OfNotGenerated.new.own.should eq(3)
        {{ Test.has_constant?("NotGenerated") }}.should be_false
      end

      it "overrides the methods of a template instance" do
        Test::OfTemplate.new.call_twice(4).should eq(8)
        TemplateOverride.new.call_twice(4).should eq(9)
      end

      it "tells a type from a nested one of the same name" do
        list = Test::EntryList.new
        list.outer(Test::Entry.new).should eq(1)
        list.make_outer.should be_a(Test::Entry)
        list.inner(Test::EntryList::Entry.new, Test::EntryList::Bool::Yes).should be_true

        Test::EntrySubList.new.inherited(Test::Entry.new).should eq(10)
        EntryOverride.new.call_outer.should eq(6)
      end

      it "passes copied structures by reference to an override" do
        Test::PointReader.new.call_all.should eq(333)
        ReaderOverride.new.call_all.should eq(456)
      end
    end
  end
end
