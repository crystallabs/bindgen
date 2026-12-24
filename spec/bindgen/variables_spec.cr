require "../spec_helper"

describe Bindgen::Variables do
  it "prefers given variables over the environment, and that over the defaults" do
    ENV["BINDGEN_SPEC_A"] = ENV["BINDGEN_SPEC_B"] = "env"
    Bindgen::Variables.given["BINDGEN_SPEC_A"] = "given"

    variables = Bindgen::Variables.build({"BINDGEN_SPEC_C" => "additional"})
    variables["BINDGEN_SPEC_A"].should eq("given")
    variables["BINDGEN_SPEC_B"].should eq("env")
    variables["BINDGEN_SPEC_C"].should eq("additional")
    variables["pointersize"].should eq("64")
  ensure
    ENV.delete("BINDGEN_SPEC_A")
    ENV.delete("BINDGEN_SPEC_B")
    Bindgen::Variables.given.delete("BINDGEN_SPEC_A")
  end
end
