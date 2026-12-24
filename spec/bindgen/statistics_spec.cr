require "../spec_helper"

describe Bindgen::Statistics do
  it "prints a stage without steps" do
    stats = Bindgen::Statistics.new
    stats.measure("Processors") { Bindgen::Statistics.new }
    stats.finish!.to_s(depth: 1).should contain("Processors")

    Bindgen::Statistics.new.finish!.to_s(depth: 1).should contain("Stage")
  end
end
