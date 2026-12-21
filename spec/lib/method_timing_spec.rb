require "rails_helper"

RSpec.describe MethodTiming do
  def build_class(&block)
    klass = Class.new do
      include Memery
      extend MethodTiming

      def self.name
        "TimedThing"
      end
    end
    klass.class_eval(&block)
    klass
  end

  it "records each call's duration labelled by class and method, and returns the result" do
    klass = build_class do
      def total(a, b = 2, scale: 1)
        (a + b) * scale
      end
      time_methods :total
    end

    expect(Metrics).to receive(:benchmark_and_histogram)
      .with("method_duration_seconds", {class: "TimedThing", method: "total"}, anything)
      .twice
      .and_call_original

    instance = klass.new
    expect(instance.total(1)).to eq(3)
    expect(instance.total(1, 3, scale: 10)).to eq(40)
  end

  it "times memoized methods only when they compute, not on memoized hits" do
    klass = build_class do
      memoize def rates(with_ltfu: false)
        [__method__, with_ltfu]
      end

      def unmemoized
        :plain
      end
      time_memoized_methods
    end

    expect(Metrics).to receive(:benchmark_and_histogram)
      .with("method_duration_seconds", {class: "TimedThing", method: "rates"}, anything)
      .twice
      .and_call_original

    instance = klass.new
    2.times { expect(instance.rates).to eq([:rates, false]) }
    2.times { expect(instance.rates(with_ltfu: true)).to eq([:rates, true]) }
    expect(instance.unmemoized).to eq(:plain)
  end

  it "keeps private methods private" do
    klass = build_class do
      private def secret
        :ok
      end
      time_methods :secret
    end

    expect(klass.private_method_defined?(:secret)).to be(true)
    expect(klass.new.send(:secret)).to eq(:ok)
  end

  it "raises when the class doesn't define the method itself" do
    expect {
      build_class { time_methods :to_s }
    }.to raise_error(ArgumentError, /doesn't define to_s/)
  end
end
