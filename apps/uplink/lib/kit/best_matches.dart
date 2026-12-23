class BestMatches<T> {
  BestMatches(this.limit, this.compare);
  final int limit;
  final Comparator<T> compare;
  final List<T> items = [];
  int total = 0;
  void add(T item) {
    total++;
    if (items.length == limit && compare(item, items.last) >= 0) return;
    var low = 0, high = items.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (compare(item, items[mid]) < 0) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    items.insert(low, item);
    if (items.length > limit) items.removeLast();
  }
}
