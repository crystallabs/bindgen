require "../../spec_helper"

describe Bindgen::Processor::SanityCheck do
  describe "OPERATOR_METHOD_NAME_RX" do
    it "accepts the operators Crystal shares with C++" do
      %w[+ - * / % & | ^ ~ << >> == != < > <= >= <=> []].each do |name|
        Bindgen::Processor::SanityCheck::OPERATOR_METHOD_NAME_RX.matches?(name).should be_true
      end
    end

    it "rejects those only C++ has" do
      ["->", "->*", ",", "&&", "||", "+=", "++", "<=>=", "<<<"].each do |name|
        Bindgen::Processor::SanityCheck::OPERATOR_METHOD_NAME_RX.matches?(name).should be_false
      end
    end
  end
end
