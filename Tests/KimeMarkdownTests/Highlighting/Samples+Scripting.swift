extension Samples {
    static let javascript = ##"""
    #!/usr/bin/env node
    'use strict';

    import { readFile } from 'node:fs/promises';

    const MAX_RETRIES = 3;
    const pattern = /^(\d+)-[a-z]+\/x$/gi;

    /**
     * Loads a JSON config.
     * @param {string} path
     */
    export async function loadConfig(path, { retries = MAX_RETRIES } = {}) {
      for (let attempt = 0; attempt < retries; attempt++) {
        try {
          const text = await readFile(path, 'utf8');
          return JSON.parse(text);
        } catch (error) {
          console.warn(`attempt ${attempt + 1} failed: ${error.message}`);
        }
      }
      return null;
    }

    class Cache extends Map {
      #hits = 0;

      get(key) {
        this.#hits += 1;
        return super.get(key) ?? undefined;
      }
    }

    const sizes = [0x1F, 0o17, 0b11, 1_000n, 1.5e3, .25];
    const half = sizes.length / 2;
    const nested = `outer ${`inner ${half}`} end`;
    const obj = { name: "cache", enabled: true, ratio: NaN };
    const re = sizes.filter((n) => n > 1).map(n => n / 2);
    // trailing comment with "quotes"
    export default { loadConfig, Cache, pattern, nested, obj, re };
    """##

    static let typescript = ##"""
    import type { Request, Response } from "express";

    export enum Status {
      Active = "active",
      Disabled = "disabled",
    }

    export interface User {
      readonly id: number;
      name: string;
      email?: string | null;
      tags: Array<string>;
    }

    type Handler<T = unknown> = (req: Request, res: Response) => Promise<T>;

    /* Decorator factory */
    function logged(label: string) {
      return (target: object, key: string | symbol): void => {
        console.log(`[${label}] ${String(key)}`);
      };
    }

    export abstract class Repository<T extends { id: number }> {
      protected items = new Map<number, T>();
      private static readonly LIMIT: number = 0x100;

      @logged("find")
      find(id: number): T | undefined {
        return this.items.get(id);
      }

      abstract save(item: T): Promise<void>;
    }

    export const handler: Handler<User[]> = async (req, res) => {
      const users = [] as User[];
      const active = users.filter((u): u is User => u.tags.includes(Status.Active));
      const count = active.length satisfies number;
      const ratio = count / 3.5e1;
      if (typeof ratio !== "number" || Number.isNaN(ratio)) {
        throw new Error(`bad ratio: ${ratio}`);
      }
      res.json({ count, ratio, ok: true });
      return active;
    };

    declare global {
      interface Window { appVersion: string }
    }
    """##

    static let python = ##"""
    #!/usr/bin/env python3
    """Inventory helpers.

    Module docstring spanning lines.
    """
    from __future__ import annotations

    import re
    from dataclasses import dataclass, field
    from typing import Iterator

    PATTERN = re.compile(r"^(?P<sku>[A-Z]{3})-\d+$")
    LIMIT = 0x_FF + 0o17 + 0b1010 + 1_000


    @dataclass(frozen=True)
    class Item:
        sku: str
        quantity: int = 0
        tags: list[str] = field(default_factory=list)

        @property
        def is_empty(self) -> bool:
            return self.quantity == 0


    class Inventory:
        def __init__(self, items: list[Item] | None = None) -> None:
            self._items = {item.sku: item for item in items or []}

        def __iter__(self) -> Iterator[Item]:
            yield from self._items.values()

        async def restock(self, sku: str, amount: float = 1.5e2) -> str:
            if sku not in self._items:
                raise KeyError(f"unknown sku {sku!r}: {{literal}} {amount:>10.2f}")
            item = self._items[sku]
            label = 'single \'quoted\''
            data = b"\x00\x01"
            complex_number = 3j
            lam = lambda x: x * 2
            return f"{item.sku} now {item.quantity + int(amount)}"  # trailing


    def main() -> None:
        inv = Inventory([Item("ABC-1", 2), Item("XYZ-9")])
        for item in inv:
            print(item, item.is_empty, True, False, None)
        matrix = [[1, 2], [3, 4]]
        product = matrix @ matrix if False else ...
    """##

    static let ruby = ##"""
    # frozen_string_literal: true

    require 'json'

    =begin
    Block comment
    spanning lines
    =end

    module Shop
      class Cart
        include Enumerable
        attr_reader :items, :owner

        TAX_RATE = 0.2
        @@instances = 0

        def initialize(owner, items = [])
          @owner = owner
          @items = items
          @@instances += 1
          $stdout.puts "created cart for #{owner.name} with #{items.size} items"
        end

        def each(&block)
          @items.each(&block)
        end

        def total?
          sum = @items.sum { |item| item[:price] * item.fetch(:qty, 1) }
          sum * (1 + TAX_RATE) > 0x10
        end

        def to_json(*args)
          { owner: @owner, items: @items, count: 1_000 }.to_json(*args)
        end

        def self.parse(text)
          return nil if text.nil? || text.empty?
          data = JSON.parse(text, symbolize_names: true)
          new(data[:owner], data.fetch(:items) { [] })
        rescue JSON::ParserError => e
          warn 'bad cart: ' + e.message
          false
        end
      end
    end

    cart = Shop::Cart.new("ann")
    puts cart.total? ? "big" : 'small' # inline comment
    pattern = /\Acart-\d+\z/i
    puts pattern.match?("cart-42"), 3.14, 0b1010, true
    """##

    static let php = ##"""
    <?php

    declare(strict_types=1);

    namespace App\Http;

    use App\Models\User;

    /**
     * Handles user requests.
     */
    #[Route('/users')]
    final class UserController extends Controller
    {
        private const PER_PAGE = 0x19;
        private array $cache = [];

        public function __construct(private readonly UserRepository $users)
        {
        }

        public function show(int $id): ?User
        {
            $user = $this->users->find($id);
            if ($user === null) {
                throw new NotFoundException("User $id not found in {$this->name()}");
            }
            // cache it
            $this->cache[$id] = $user;
            return $user;
        }

        public static function format(float $amount = 1.5e3): string
        {
            $label = 'Total: \'' . number_format($amount, 2) . '\'';
            $flags = 0b101 | 017 | 1_000;
            # hash comment
            return sprintf("%s (%d)\n", $label, $flags) ?? '';
        }

        protected function isAdmin(User $user): bool
        {
            return $user->role === 'admin' && TRUE || false;
        }
    }

    $controller = new UserController(new UserRepository());
    echo $controller->show(42)?->email;
    ?>
    """##

    static let sql = ##"""
    -- Monthly revenue report
    /* Multi-line
       comment */
    CREATE TABLE IF NOT EXISTS orders (
        id          BIGINT PRIMARY KEY,
        customer_id INTEGER NOT NULL REFERENCES customers (id),
        total       DECIMAL(10, 2) DEFAULT 0.00,
        status      VARCHAR(16) NOT NULL DEFAULT 'pending',
        created_at  TIMESTAMP WITH TIME ZONE DEFAULT now()
    );

    CREATE INDEX idx_orders_created ON orders (created_at);

    INSERT INTO orders (id, customer_id, total, status)
    VALUES (1, 42, 19.99, 'paid'),
           (2, 42, 5e2, 'it''s pending');

    SELECT
        c.name AS "Customer Name",
        date_trunc('month', o.created_at) AS month,
        COUNT(*) AS order_count,
        SUM(o.total) FILTER (WHERE o.status = 'paid') AS revenue,
        CASE WHEN SUM(o.total) > 1000 THEN 'gold' ELSE 'standard' END AS tier
    FROM orders o
    JOIN customers c ON c.id = o.customer_id
    WHERE o.created_at >= :start_date
      AND o.status IN ('paid', 'shipped')
      AND c.email IS NOT NULL
      AND c.deleted = FALSE
    GROUP BY c.name, month
    HAVING COUNT(*) > 0x0A
    ORDER BY revenue DESC
    LIMIT 10;

    update orders set status = 'archived' where created_at < @cutoff;
    """##
}
