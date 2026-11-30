# Module A - Описание структуры набора данных

## 1. Сущности источника (`stg.*`)

### `stg.orders`
- `order_id` - идентификатор заказа.
- `customer_id` - идентификатор клиента.
- `order_status` - статус заказа.
- `order_purchase_ts` - дата/время покупки.
- `order_approved_at` - дата/время подтверждения заказа.
- `order_delivered_carrier_date` - дата передачи в доставку.
- `order_delivered_ts` - фактическая дата доставки.
- `order_estimated_delivery_ts` - плановая дата доставки.

### `stg.order_items`
- `order_id` - ссылка на заказ.
- `order_item_id` - номер позиции в заказе.
- `product_id` - идентификатор товара.
- `seller_id` - идентификатор продавца.
- `shipping_limit_date` - крайний срок отправки.
- `price` - цена позиции.
- `freight_value` - стоимость доставки позиции.

### `stg.payments`
- `order_id` - ссылка на заказ.
- `payment_sequential` - номер платежа по заказу.
- `payment_type` - тип оплаты.
- `payment_installments` - количество частей оплаты.
- `payment_value` - сумма платежа.

### `stg.products`
- `product_id` - идентификатор товара.
- `product_category_name` - категория товара.
- `product_name_lenght` - длина названия.
- `product_description_lenght` - длина описания.
- `product_photos_qty` - количество фото.
- `product_weight_g` - вес в граммах.
- `product_length_cm` - длина.
- `product_height_cm` - высота.
- `product_width_cm` - ширина.

### `stg.customers`
- `customer_id` - технический идентификатор клиента.
- `customer_unique_id` - бизнес-идентификатор клиента.
- `customer_zip_code_prefix` - индекс.
- `customer_city` - город.
- `customer_state` - штат/регион.

## 2. Витрины модуля A (`team_1.*`)

### `team_1.team_1_sales_daily`
Дневная агрегированная витрина продаж.
- `sales_date` - дата продажи (ключ).
- `orders_cnt` - количество заказов.
- `items_cnt` - количество позиций.
- `unique_customers_cnt` - уникальные клиенты.
- `gross_item_revenue` - сумма по позициям без доставки.
- `freight_revenue` - сумма доставки.
- `total_revenue` - итоговая выручка (`price + freight`).
- `avg_order_value` - средний чек.
- `payment_total` - сумма платежей.
- `payment_gap` - расхождение платежей и рассчитанной выручки.
- `updated_at` - время последнего пересчёта.

### `team_1.team_1_product_sales`
Дневная витрина продаж в разрезе товара.
- `sales_date` - дата продажи (часть ключа).
- `product_id` - товар (часть ключа).
- `product_category_name` - категория.
- `orders_cnt` - число заказов с товаром.
- `items_cnt` - число проданных позиций.
- `gross_item_revenue` - выручка по цене товара.
- `freight_revenue` - выручка по доставке.
- `total_revenue` - суммарная выручка.
- `updated_at` - время последнего пересчёта.

## 3. Таблицы контроля качества

### `team_1.team_1_etl_run_log`
Журнал запусков инкрементального расчёта:
- границы окна пересчёта;
- объём источника;
- количество upsert-строк;
- число найденных DQ отклонений.

### `team_1.team_1_dq_issues`
Регистр найденных DQ-проблем с деталями:
- название проверки;
- критичность (`error`/`warning`);
- количество проблемных строк.
