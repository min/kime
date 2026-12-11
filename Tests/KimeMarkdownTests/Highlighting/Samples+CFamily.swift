extension Samples {
    static let swift = ##"""
    import Foundation

    /// A tiny cache. /* not a block comment here */
    @MainActor
    final class ImageCache<Key: Hashable>: Sendable {
        private var storage: [Key: Data] = [:]
        let limit = 0x1F_FF
        let mask = 0b1010_0101
        let perms = 0o755
        let ratio = 1.5e-3
        static let shared = ImageCache<String>()

        func image(for key: Key) async throws -> Data? {
            guard let data = storage[key] else { return nil }
            print("found \(key) with \(data.count) bytes\n")
            return data
        }

        /* outer /* inner */ still outer */
        func describe() -> String {
            let raw = #"C:\path\#(limit) "quoted""#
            let multi = """
                Line one \(limit + 1)
                "Quoted" line
                """
            return raw + multi
        }
    }

    #if DEBUG
    extension ImageCache {
        var isEmpty: Bool { storage.isEmpty }
    }
    #endif

    enum Shape {
        case circle(radius: Double)
        case square(Double)
    }

    let names = ["a", "b"].map { $0.uppercased() }
    let ok = true && !false
    let nothing: Int? = nil
    let café = "naïve 😀 emoji"
    """##

    static let objc = ##"""
    #import <Foundation/Foundation.h>
    #import "MyView.h"

    #define MAX_ITEMS 64

    NS_ASSUME_NONNULL_BEGIN

    /// A view that counts taps.
    @interface TapCounter : NSObject
    @property (nonatomic, copy) NSString *title;
    @property (nonatomic, assign) NSInteger count;
    - (void)tapWithSender:(id)sender;
    @end

    @implementation TapCounter

    - (instancetype)init {
        self = [super init];
        if (self) {
            _title = @"Taps: \"none\"";
            _count = 0x10;
        }
        return self;
    }

    - (void)tapWithSender:(id)sender {
        self.count += 1;
        NSLog(@"tapped %ld times", (long)self.count);
        /* block comment
           spanning lines */
        NSArray *items = @[@1, @2.5, @YES];
        NSDictionary *map = @{@"key": @"value"};
        [self.delegate counter:self didReachCount:self.count];
        if (self.count > MAX_ITEMS && items.count != 0) {
            self.title = nil;
        }
        BOOL done = NO;
        char c = 'x';
        float f = 3.5f;
    }

    @end

    NS_ASSUME_NONNULL_END
    """##

    static let c = ##"""
    #include <stdio.h>
    #include <stdlib.h>
    #include "list.h"

    #define BUFFER_SIZE 0x400
    #define SQUARE(x) ((x) * (x))

    /* A singly linked list node. */
    typedef struct node {
        int value;
        struct node *next;
    } node_t;

    static const char *greeting = "hello, \"world\"\n";

    // Push a value onto the list.
    static node_t *push(node_t *head, int value) {
        node_t *n = malloc(sizeof *n);
        if (n == NULL) {
            return head;
        }
        n->value = value;
        n->next = head;
        return n;
    }

    int main(int argc, char **argv) {
        node_t *list = NULL;
        for (int i = 0; i < 10; i++) {
            list = push(list, i * 2);
        }
        unsigned long mask = 0777UL;
        double ratio = 6.02e23;
        float half = .5f;
        char tab = '\t';
        size_t count = 0;
        while (list != NULL) {
            printf("%d%c", list->value, tab);
            node_t *next = list->next;
            free(list);
            list = next;
            count++;
        }
    #ifdef DEBUG
        fprintf(stderr, "freed %zu nodes\n", count);
    #endif
        return argc > 1 ? EXIT_SUCCESS : 0;
    }
    """##

    static let cpp = ##"""
    #include <iostream>
    #include <vector>
    #include <string_view>

    namespace geometry {

    template <typename T>
    struct Point {
        T x{};
        T y{};
        constexpr auto operator+(const Point& other) const noexcept -> Point {
            return {x + other.x, y + other.y};
        }
    };

    enum class Color : std::uint8_t { Red = 0b0001, Green = 0b0010, Blue = 0b0100 };

    class Canvas final {
    public:
        explicit Canvas(std::size_t width) : width_(width) {}
        virtual ~Canvas() = default;

        [[nodiscard]] std::size_t width() const { return width_; }

    private:
        std::size_t width_ = 1'000'000;
    };

    }  // namespace geometry

    int main() {
        using namespace std::literals;
        auto path = R"raw(C:\temp\"quoted")raw";
        auto wide = L"wide";
        auto utf = u8"utf-8 text";
        std::vector<geometry::Point<int>> points{{1, 2}, {3, 4}};
        for (const auto& p : points) {
            std::cout << p.x << ", " << p.y << '\n';
        }
        bool ok = nullptr == nullptr && true;
        double big = 1.5e+10;
        long hex = 0xDEAD'BEEFL;
        static_assert(sizeof(int) >= 4, "int too small");
        /* multi
           line */
        return ok ? 0 : 1;
    }
    """##

    static let csharp = ##"""
    using System;
    using System.Collections.Generic;
    using System.Threading.Tasks;

    namespace Shop.Orders
    {
        /// <summary>An order line.</summary>
        public record OrderLine(string Sku, int Quantity, decimal Price);

        [Serializable]
        public sealed class OrderService : IOrderService
        {
            private readonly List<OrderLine> _lines = new();
            private const int MaxLines = 0x40;
            public event EventHandler? Changed;

            public async Task<decimal> TotalAsync(bool includeTax = true)
            {
                await Task.Delay(10);
                decimal total = 0m;
                foreach (var line in _lines)
                {
                    total += line.Price * line.Quantity;
                }
                var label = $"Total: {total:C} for {_lines.Count} lines";
                var path = @"C:\orders\""today""";
                var raw = """
                    Raw "text" here
                    """;
                Console.WriteLine(label + path + raw);
                return includeTax ? total * 1.2m : total;
            }

    #region Helpers
            public void Add(OrderLine line)
            {
                if (line is null) throw new ArgumentNullException(nameof(line));
                _lines.Add(line);
                Changed?.Invoke(this, EventArgs.Empty);
                char sep = ',';
                long big = 1_000_000L;
                float ratio = 2.5e-3f;
            }
    #endregion
        }
    }
    """##

    static let java = ##"""
    package com.example.inventory;

    import java.util.List;
    import java.util.Map;

    /**
     * Tracks stock levels.
     */
    @SuppressWarnings("unchecked")
    public final class Inventory<T extends Comparable<T>> implements Iterable<T> {
        private static final int CAPACITY = 1_024;
        private static final long MASK = 0xFFFF_FFFFL;
        private final Map<String, Integer> counts = new java.util.HashMap<>();

        @Override
        public java.util.Iterator<T> iterator() {
            return null;
        }

        public int add(String sku, int amount) throws IllegalArgumentException {
            if (amount <= 0) {
                throw new IllegalArgumentException("amount must be > 0: " + amount);
            }
            counts.merge(sku, amount, Integer::sum);
            return counts.getOrDefault(sku, 0);
        }

        public String report() {
            var text = """
                Inventory "report"
                """;
            char marker = '*';
            double ratio = 0.75d;
            int octal = 017;
            int binary = 0b1100;
            boolean empty = counts.isEmpty() && true;
            // TODO: format nicely
            return text + marker + ratio + octal + binary + empty;
        }

        enum Level { LOW, HIGH }

        record Entry(String sku, int count) {}
    }
    """##

    static let kotlin = ##"""
    package app.weather

    import kotlinx.coroutines.flow.Flow

    /* Weather /* nested */ models */
    @JvmInline
    value class Celsius(val degrees: Double)

    data class Forecast(
        val city: String,
        val temps: List<Celsius>,
        val note: String? = null,
    )

    sealed interface Result<out T> {
        data class Ok<T>(val value: T) : Result<T>
        object Loading : Result<Nothing>
    }

    const val MAX_DAYS = 0x0E
    private val pattern = """\d+ "days"""".toRegex()

    fun Forecast.describe(): String {
        val avg = temps.map { it.degrees }.average()
        val label = when {
            avg > 30.0 -> "hot"
            avg < 1e1 -> "cold"
            else -> "mild"
        }
        return "Forecast for $city: ${"%.1f".format(avg)}°C is $label\n"
    }

    suspend fun load(days: Int = 7): Result<Forecast> {
        require(days in 1..MAX_DAYS) { "days out of range: $days" }
        val big = 1_000_000L
        val bits = 0b1011
        val ch = 'k'
        val flag = true || false
        // Fetch the forecast
        return Result.Loading
    }
    """##

    static let go = ##"""
    package main

    import (
    	"errors"
    	"fmt"
    	"strings"
    )

    // Shape is anything with an area.
    type Shape interface {
    	Area() float64
    }

    type Rect struct {
    	Width, Height float64
    	Tags          []string `json:"tags,omitempty"`
    }

    const (
    	maxShapes = 1 << 10
    	hexMask   = 0xFF_FF
    	octPerm   = 0o644
    	binFlags  = 0b1010
    	imag      = 2.5i
    )

    var ErrEmpty = errors.New("no shapes")

    func (r Rect) Area() float64 {
    	return r.Width * r.Height
    }

    /* Total sums the areas.
       It returns ErrEmpty for no shapes. */
    func Total(shapes ...Shape) (float64, error) {
    	if len(shapes) == 0 {
    		return 0, ErrEmpty
    	}
    	var sum float64
    	for _, s := range shapes {
    		sum += s.Area()
    	}
    	return sum, nil
    }

    func main() {
    	r := Rect{Width: 3, Height: 4.5e0}
    	total, err := Total(r, Rect{1, 1, nil})
    	if err != nil {
    		panic(err)
    	}
    	ch := make(chan rune, 1)
    	ch <- 'x'
    	go func() { fmt.Println(strings.ToUpper("done"), <-ch) }()
    	fmt.Printf("total=%.2f\n", total)
    	defer fmt.Println(true, iota)
    }
    """##

    static let rust = ##"""
    use std::collections::HashMap;
    use std::fmt::{self, Display};

    /// A parsed configuration value.
    #[derive(Debug, Clone, PartialEq)]
    pub enum Value {
        Int(i64),
        Text(String),
        Flag(bool),
    }

    /* Outer /* nested */ comment */
    pub struct Config<'a> {
        name: &'a str,
        entries: HashMap<String, Value>,
    }

    impl<'a> Config<'a> {
        pub const MAX: usize = 0xFF_usize;

        pub fn new(name: &'a str) -> Self {
            Self { name, entries: HashMap::new() }
        }

        pub fn insert(&mut self, key: &str, value: Value) -> Option<Value> {
            self.entries.insert(key.to_owned(), value)
        }
    }

    impl Display for Value {
        fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            match self {
                Value::Int(n) => write!(f, "{n}"),
                Value::Text(s) => write!(f, "\"{}\"", s),
                Value::Flag(b) => write!(f, "{}", if *b { "yes" } else { "no" }),
            }
        }
    }

    fn main() {
        let mut config = Config::new("app");
        let raw = r#"C:\path "quoted""#;
        let bytes = b"bytes\n";
        let ch = '\u{1F600}';
        let big = 1_000_000u64;
        let float = 2.5e-3_f32;
        let bits = 0b1010_1010u8;
        let oct = 0o777;
        config.insert("debug", Value::Flag(true));
        println!("{} {raw} {bytes:?} {ch} {big} {float} {bits} {oct}", config.name);
        'outer: loop { break 'outer; }
    }
    """##
}
