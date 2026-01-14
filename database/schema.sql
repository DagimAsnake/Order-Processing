-- Order Processing System Database Schema
-- Multi-tenant system with Row Level Security

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ============================================
-- TABLES
-- ============================================

-- Businesses (Tenants)
CREATE TABLE businesses (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name TEXT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Products
CREATE TABLE products (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    stock INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0),
    price DECIMAL(10, 2) NOT NULL CHECK (price >= 0),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Customers
CREATE TABLE customers (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    email TEXT NOT NULL,
    credit_limit DECIMAL(10, 2) NOT NULL DEFAULT 0 CHECK (credit_limit >= 0),
    current_balance DECIMAL(10, 2) NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Orders
CREATE TABLE orders (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
    total_amount DECIMAL(10, 2) NOT NULL CHECK (total_amount >= 0),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'completed', 'cancelled')),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Order Items
CREATE TABLE order_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    product_id UUID NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    unit_price DECIMAL(10, 2) NOT NULL CHECK (unit_price >= 0),
    subtotal DECIMAL(10, 2) NOT NULL CHECK (subtotal >= 0)
);

-- Transactions (for tracking credit usage)
CREATE TABLE transactions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
    order_id UUID REFERENCES orders(id) ON DELETE SET NULL,
    amount DECIMAL(10, 2) NOT NULL,
    transaction_type TEXT NOT NULL CHECK (transaction_type IN ('purchase', 'payment')),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- ============================================
-- INDEXES for Performance
-- ============================================

CREATE INDEX idx_products_business_id ON products(business_id);
CREATE INDEX idx_customers_business_id ON customers(business_id);
CREATE INDEX idx_orders_business_id ON orders(business_id);
CREATE INDEX idx_orders_customer_id ON orders(customer_id);
CREATE INDEX idx_order_items_order_id ON order_items(order_id);
CREATE INDEX idx_order_items_product_id ON order_items(product_id);
CREATE INDEX idx_transactions_business_id ON transactions(business_id);
CREATE INDEX idx_transactions_customer_id ON transactions(customer_id);
CREATE INDEX idx_transactions_order_id ON transactions(order_id);
CREATE INDEX idx_transactions_created_at ON transactions(created_at);
CREATE INDEX idx_orders_created_at ON orders(created_at);

-- ============================================
-- FUNCTIONS
-- ============================================

-- Function to process a purchase atomically
CREATE OR REPLACE FUNCTION process_purchase(
    p_business_id UUID,
    p_customer_id UUID,
    p_items JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_id UUID;
    v_total_amount DECIMAL(10, 2) := 0;
    v_item JSONB;
    v_product_id UUID;
    v_quantity INTEGER;
    v_unit_price DECIMAL(10, 2);
    v_subtotal DECIMAL(10, 2);
    v_current_stock INTEGER;
    v_customer_credit_limit DECIMAL(10, 2);
    v_customer_current_balance DECIMAL(10, 2);
    v_new_balance DECIMAL(10, 2);
BEGIN
    -- Validate customer belongs to business
    SELECT credit_limit, current_balance
    INTO v_customer_credit_limit, v_customer_current_balance
    FROM customers
    WHERE id = p_customer_id AND business_id = p_business_id
    FOR UPDATE;
    
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Customer not found or does not belong to business';
    END IF;
    
    -- Calculate total and validate stock
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
        v_product_id := (v_item->>'productId')::UUID;
        v_quantity := (v_item->>'quantity')::INTEGER;
        
        -- Lock and validate product
        SELECT stock, price
        INTO v_current_stock, v_unit_price
        FROM products
        WHERE id = v_product_id AND business_id = p_business_id
        FOR UPDATE;
        
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product not found or does not belong to business';
        END IF;
        
        IF v_current_stock < v_quantity THEN
            RAISE EXCEPTION 'Insufficient stock for product %', v_product_id;
        END IF;
        
        v_subtotal := v_unit_price * v_quantity;
        v_total_amount := v_total_amount + v_subtotal;
    END LOOP;
    
    -- Validate credit limit
    v_new_balance := v_customer_current_balance + v_total_amount;
    IF v_new_balance > v_customer_credit_limit THEN
        RAISE EXCEPTION 'Purchase would exceed credit limit. Current balance: %, Credit limit: %, Purchase amount: %',
            v_customer_current_balance, v_customer_credit_limit, v_total_amount;
    END IF;
    
    -- Create order
    INSERT INTO orders (business_id, customer_id, total_amount, status)
    VALUES (p_business_id, p_customer_id, v_total_amount, 'completed')
    RETURNING id INTO v_order_id;
    
    -- Create order items and update stock
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
        v_product_id := (v_item->>'productId')::UUID;
        v_quantity := (v_item->>'quantity')::INTEGER;
        
        SELECT price INTO v_unit_price
        FROM products
        WHERE id = v_product_id;
        
        v_subtotal := v_unit_price * v_quantity;
        
        -- Insert order item
        INSERT INTO order_items (order_id, product_id, quantity, unit_price, subtotal)
        VALUES (v_order_id, v_product_id, v_quantity, v_unit_price, v_subtotal);
        
        -- Decrement stock
        UPDATE products
        SET stock = stock - v_quantity
        WHERE id = v_product_id;
    END LOOP;
    
    -- Update customer balance
    UPDATE customers
    SET current_balance = v_new_balance
    WHERE id = p_customer_id;
    
    -- Create transaction record
    INSERT INTO transactions (business_id, customer_id, order_id, amount, transaction_type)
    VALUES (p_business_id, p_customer_id, v_order_id, v_total_amount, 'purchase');
    
    -- Return result
    RETURN jsonb_build_object(
        'orderId', v_order_id,
        'totalAmount', v_total_amount,
        'newBalance', v_new_balance
    );
END;
$$;

-- Function to get overdue customers (unpaid balances older than 30 days)
CREATE OR REPLACE FUNCTION get_overdue_customers(p_business_id UUID)
RETURNS TABLE (
    id UUID,
    name TEXT,
    email TEXT,
    current_balance DECIMAL(10, 2),
    credit_limit DECIMAL(10, 2),
    oldest_unpaid_date TIMESTAMP WITH TIME ZONE,
    days_overdue INTEGER
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT 
        c.id,
        c.name,
        c.email,
        c.current_balance,
        c.credit_limit,
        MIN(t.created_at) as oldest_unpaid_date,
        EXTRACT(DAY FROM (NOW() - MIN(t.created_at)))::INTEGER as days_overdue
    FROM customers c
    INNER JOIN transactions t ON t.customer_id = c.id
    WHERE 
        c.business_id = p_business_id
        AND c.current_balance > 0
        AND t.transaction_type = 'purchase'
        AND t.created_at < NOW() - INTERVAL '30 days'
    GROUP BY c.id, c.name, c.email, c.current_balance, c.credit_limit
    HAVING MIN(t.created_at) < NOW() - INTERVAL '30 days'
    ORDER BY c.current_balance DESC;
END;
$$;

-- ============================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================

-- Enable RLS on all tables
ALTER TABLE businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
ALTER TABLE customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE transactions ENABLE ROW LEVEL SECURITY;

-- Businesses: Users can only see their own business (if using auth)
-- For server-side, we'll use service role key and filter explicitly
CREATE POLICY "Businesses are viewable by everyone" ON businesses
    FOR SELECT USING (true);

-- Products: Filter by business_id
CREATE POLICY "Products are viewable by business" ON products
    FOR SELECT USING (true); -- We filter by business_id in queries

CREATE POLICY "Products are insertable by business" ON products
    FOR INSERT WITH CHECK (true); -- We validate business_id in application

CREATE POLICY "Products are updatable by business" ON products
    FOR UPDATE USING (true); -- We validate business_id in application

-- Customers: Filter by business_id
CREATE POLICY "Customers are viewable by business" ON customers
    FOR SELECT USING (true);

CREATE POLICY "Customers are insertable by business" ON customers
    FOR INSERT WITH CHECK (true);

CREATE POLICY "Customers are updatable by business" ON customers
    FOR UPDATE USING (true);

-- Orders: Filter by business_id
CREATE POLICY "Orders are viewable by business" ON orders
    FOR SELECT USING (true);

CREATE POLICY "Orders are insertable by business" ON orders
    FOR INSERT WITH CHECK (true);

CREATE POLICY "Orders are updatable by business" ON orders
    FOR UPDATE USING (true);

-- Order Items: Accessible through orders
CREATE POLICY "Order items are viewable by business" ON order_items
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM orders
            WHERE orders.id = order_items.order_id
        )
    );

CREATE POLICY "Order items are insertable by business" ON order_items
    FOR INSERT WITH CHECK (true);

-- Transactions: Filter by business_id
CREATE POLICY "Transactions are viewable by business" ON transactions
    FOR SELECT USING (true);

CREATE POLICY "Transactions are insertable by business" ON transactions
    FOR INSERT WITH CHECK (true);

-- ============================================
-- SAMPLE DATA (Optional - for testing)
-- ============================================

-- Uncomment to insert sample data for testing
/*
INSERT INTO businesses (id, name) VALUES
    ('00000000-0000-0000-0000-000000000001', 'Business A'),
    ('00000000-0000-0000-0000-000000000002', 'Business B');

INSERT INTO products (business_id, name, stock, price) VALUES
    ('00000000-0000-0000-0000-000000000001', 'Product 1', 100, 10.00),
    ('00000000-0000-0000-0000-000000000001', 'Product 2', 50, 25.00);

INSERT INTO customers (business_id, name, email, credit_limit) VALUES
    ('00000000-0000-0000-0000-000000000001', 'John Doe', 'john@example.com', 1000.00),
    ('00000000-0000-0000-0000-000000000001', 'Jane Smith', 'jane@example.com', 500.00);
*/
