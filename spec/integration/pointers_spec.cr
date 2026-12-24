require "./spec_helper"

describe "pointers to and references to pointers" do
  it "works" do
    build_and_run("pointers") do
      class Doubling < Test::Node
        def combine(a, b) : Int32
          (a.value + b.value) * 2
        end
      end

      it "reads a reference to a pointer like the pointer" do
        node = Test::Node.new
        node.link.value.should eq(5)
        node.const_link.value.should eq(5)
        node.const_address.value.should eq(5)
      end

      it "returns pointers to qualified types" do
        node = Test::Node.new
        node.const_addresses.value.value.should eq(5)
        node.port_address.value.should eq(3)
        String.new(node.names[1]).should eq("two")
      end

      it "takes a pointer to a constant pointer" do
        pointer = Pointer.malloc(1, 7)
        Test::Node.sum(pointerof(pointer)).should eq(8)
      end

      it "overrides a virtual method taking references to pointers" do
        Test::Node.new.call_combine.should eq(10)
        Doubling.new.call_combine.should eq(20)
      end
    end
  end
end
