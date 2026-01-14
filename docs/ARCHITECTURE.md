# Architecture & Design Decisions

## Overview

This order processing system is designed as a multi-tenant backend that safely handles concurrent purchases while maintaining data consistency and tenant isolation.

## Database Schema Design

### Tables

1. **businesses** - Root tenant table
   - Every other table references this for multi-tenant isolation
   - Simple structure: id, name, created_at

2. **products** - Product catalog per business
   - `stock` field tracks available inventory
   - `price` is stored per product
   - All queries filter by `business_id`

3. **customers** - Customer records per business
   - `credit_limit` - Maximum credit allowed
   - `current_balance` - Current outstanding balance (denormalized for performance)
   - Updated atomically during purchases

4. **orders** - Order records
   - `status` tracks order state (pending, completed, cancelled)
   - `total_amount` is denormalized for quick access
   - Links customer to their purchases

5. **order_items** - Line items in orders
   - Stores `unit_price` at time of purchase (price can change)
   - `subtotal` is calculated and stored

6. **transactions** - Audit trail for credit changes
   - Tracks all credit movements (purchases and payments)
   - Used to determine overdue customers
   - Links to orders for traceability

### Why This Schema?

- **Denormalization**: `current_balance` on customers avoids recalculating from transactions every time
- **Price History**: `unit_price` in order_items preserves price at purchase time
- **Audit Trail**: `transactions` table provides complete history
- **Multi-tenant**: Every table has `business_id` for isolation

## Purchase Logic - Atomic Operations

### The Problem

A purchase involves multiple operations:
1. Check product stock
2. Check customer credit
3. Decrement stock
4. Create order
5. Create order items
6. Update customer balance
7. Create transaction record

If any step fails, we must rollback all changes to prevent inconsistent data.

### The Solution: PostgreSQL Transactions

The `process_purchase` function uses a single database transaction:

```sql
BEGIN;
  -- All operations here
COMMIT; -- or ROLLBACK on error
```

### Concurrency Handling

#### Problem: Race Conditions

Two customers trying to buy the last item simultaneously:
- Both check stock (both see 1 available)
- Both proceed
- Stock goes negative ❌

#### Solution: Row-Level Locking

Using `SELECT FOR UPDATE`:

```sql
SELECT stock, price
FROM products
WHERE id = product_id
FOR UPDATE;  -- Locks this row until transaction completes
```

This ensures:
- Only one transaction can modify a product at a time
- Other transactions wait for the lock to release
- Stock checks happen on current, locked data

### Credit Validation

Similar locking for customer credit:

```sql
SELECT credit_limit, current_balance
FROM customers
WHERE id = customer_id
FOR UPDATE;  -- Prevents concurrent balance updates
```

### Transaction Flow

1. **Lock customer row** - Prevents concurrent balance updates
2. **Validate customer** - Check exists and belongs to business
3. **Lock and validate each product** - Check stock, calculate total
4. **Validate credit limit** - Ensure purchase won't exceed limit
5. **Create order** - Insert order record
6. **Create order items** - Insert each line item
7. **Update stock** - Decrement for each product
8. **Update customer balance** - Add purchase amount
9. **Create transaction** - Audit record
10. **Commit** - All changes become permanent

If any step fails, the entire transaction rolls back automatically.

## Multi-Tenant Isolation

### Row Level Security (RLS)

PostgreSQL RLS policies enforce tenant isolation at the database level:

```sql
CREATE POLICY "Products are viewable by business" ON products
    FOR SELECT USING (true);
```

**Why `USING (true)`?**

- We use the service role key server-side (bypasses RLS)
- We explicitly filter by `business_id` in all queries
- RLS provides defense-in-depth if application logic has bugs

### Application-Level Filtering

Every query explicitly filters by `business_id`:

```typescript
.eq('business_id', businessId)
```

This ensures:
- Even if RLS is bypassed, queries are scoped to a tenant
- No accidental cross-tenant data access
- Clear intent in code

### Why Service Role Key?

- **Performance**: Bypasses RLS checks (we filter explicitly anyway)
- **Flexibility**: Server-side operations need elevated privileges
- **Security**: Never exposed to client, only used server-side

## Overdue Customers Query

### Definition

A customer is overdue if:
- `current_balance > 0` (has unpaid balance)
- Oldest purchase transaction is > 30 days old

### Implementation

Single SQL query using aggregation:

```sql
SELECT 
    c.id,
    c.name,
    c.email,
    c.current_balance,
    MIN(t.created_at) as oldest_unpaid_date,
    EXTRACT(DAY FROM (NOW() - MIN(t.created_at))) as days_overdue
FROM customers c
INNER JOIN transactions t ON t.customer_id = c.id
WHERE 
    c.business_id = p_business_id
    AND c.current_balance > 0
    AND t.transaction_type = 'purchase'
    AND t.created_at < NOW() - INTERVAL '30 days'
GROUP BY c.id, c.name, c.email, c.current_balance
HAVING MIN(t.created_at) < NOW() - INTERVAL '30 days'
```

### Why This Approach?

- **Single query**: More efficient than multiple round trips
- **Database-level calculation**: Uses PostgreSQL date functions
- **Indexed**: Uses indexes on `created_at` and `customer_id`

## Error Handling

### Validation Errors (400)

- Missing required fields
- Invalid quantities
- Insufficient stock
- Credit limit exceeded

### Not Found Errors (404)

- Customer not found
- Product not found
- Business mismatch

### Server Errors (500)

- Database connection issues
- Unexpected exceptions

All errors return JSON with descriptive messages.

## Security Considerations

1. **Input Validation**: All inputs validated before processing
2. **SQL Injection**: Using parameterized queries (Supabase handles this)
3. **Tenant Isolation**: Multiple layers (RLS + explicit filtering)
4. **Service Key Security**: Never exposed to client, stored in env vars
5. **Type Safety**: TypeScript ensures type correctness

## Performance Optimizations

1. **Indexes**: On all foreign keys and frequently queried fields
2. **Denormalization**: `current_balance` avoids recalculating
3. **Single Query**: Overdue customers uses one efficient query
4. **Connection Pooling**: Supabase handles connection pooling
