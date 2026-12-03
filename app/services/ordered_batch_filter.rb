# Filters an ordered relation without loading every candidate and its associations.
class OrderedBatchFilter
  BATCH_SIZE = 20

  def self.call(scope, limit:, &predicate)
    return [] if limit <= 0

    results = []
    offset = 0

    loop do
      batch = scope.limit(BATCH_SIZE).offset(offset).to_a
      batch.each do |record|
        results << record if predicate.call(record)
        return results if results.size == limit
      end
      break if batch.size < BATCH_SIZE

      offset += batch.size
    end
    results
  end
end
