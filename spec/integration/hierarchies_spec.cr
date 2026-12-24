require "./spec_helper"

describe "a configuration of class hierarchies" do
  it "works" do
    build_and_run("hierarchies") do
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

      it "passes copied structures by reference to an override" do
        Test::PointReader.new.call_all.should eq(333)
        ReaderOverride.new.call_all.should eq(456)
      end
    end
  end
end
