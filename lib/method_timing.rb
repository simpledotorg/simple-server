# Records how long methods take in the method_duration_seconds Prometheus
# histogram, labelled by class and method, so slow reporting code can be found
# in Grafana. Labels never include arguments, which keeps cardinality bounded
# and keeps region and patient identifiers out of metrics.
#
#   class SomeQuery
#     extend MethodTiming
#     def call ... end
#     time_methods :call
#   end
#
# Call it after the methods are defined. Memoized (Memery) methods are wrapped
# underneath the memoization, so only real computation is timed, not cached
# hits.
module MethodTiming
  METRIC = "method_duration_seconds"
  DESCRIPTION = "Time spent in instrumented reporting methods"

  def time_methods(*method_names)
    method_names.each do |method_name|
      original = own_instance_method(method_name)
      labels = {class: name, method: method_name.to_s}
      visibility = method_visibility(method_name)

      define_method(method_name) do |*args, &block|
        Metrics.benchmark_and_histogram(METRIC, labels, DESCRIPTION) do
          original.bind_call(self, *args, &block)
        end
      end
      ruby2_keywords(method_name)
      send(visibility, method_name)
    end
  end

  def time_memoized_methods
    memoized = (instance_methods(false) + private_instance_methods(false)).select { |m| memoized?(m) }
    time_methods(*memoized)
  end

  private

  # Memery prepends its memoizing wrapper, so instance_method returns the
  # wrapper. Step past it to the method this class defines.
  def own_instance_method(method_name)
    method = instance_method(method_name)
    method = method.super_method while method && method.owner != self
    raise ArgumentError, "#{name} doesn't define #{method_name}" unless method
    method
  end

  def method_visibility(method_name)
    if private_method_defined?(method_name)
      :private
    elsif protected_method_defined?(method_name)
      :protected
    else
      :public
    end
  end
end
