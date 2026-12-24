require "./spec_helper"

describe "the cookbooks for C" do
  {"bare-c", "boehmgc-c"}.each do |cookbook|
    it "copies a structure returned by value with #{cookbook}" do
      ENV["SPEC_COOKBOOK"] = cookbook

      build_and_run("c_cookbook") do
        it "works" do
          Test::Vec.new(3, 4).twice.sum.should eq(14)
        end
      end
    ensure
      ENV.delete("SPEC_COOKBOOK")
    end
  end
end
