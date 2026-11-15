/* a small C program for the foreign-wasm detranspile check: loops, a switch, memory, a global, data */
static const char greeting[] = "hello from C";
static int counter = 7;

int fib(int n) {
  int a = 0, b = 1;
  for (int i = 0; i < n; i++) { int t = a + b; a = b; b = t; }
  return a;
}

int classify(int x) {
  switch (x) {
    case 0: return 10;
    case 1: return 20;
    case 2: return 35;
    case 3: return 47;
    default: return -1;
  }
}

int sum(const int *xs, int n) {
  int s = 0;
  for (int i = 0; i < n; i++) s += xs[i];
  return s;
}

int greeting_len(void) {
  int n = 0;
  while (greeting[n]) n++;
  return n + counter;
}

long long mix(long long a, double d) { counter++; return a * 3 + (long long)(d * 2.0); }
