# Order Processing System - Backend Implementation

A multi-tenant order processing system built with Supabase (PostgreSQL) and Next.js server-side logic.

## Supabase Setup Requirements

### 1. Create a Supabase Project

1. Go to [https://supabase.com](https://supabase.com)
2. Sign up or log in
3. Create a new project

### 2. Get Your API Keys

Once your project is created, you'll need:

1. **Project URL**: 

   - Format: `https://xxxxx.supabase.co`

2. **Anon/Public Key**: `anon` `public`

   - This is safe to use in client-side code
   - We'll use this for RLS-protected operations

3. **Service Role Key**: `service_role` `secret`
   -  **KEEP THIS SECRET** - Never expose this in client-side code
   - This bypasses Row Level Security (RLS)
   - We'll use this for server-side operations that need elevated privileges

### 3. Environment Variables

Create a `.env.local` file in the root directory:

```env
NEXT_PUBLIC_SUPABASE_URL=your_project_url_here
NEXT_PUBLIC_SUPABASE_ANON_KEY=your_anon_key_here
SUPABASE_SERVICE_ROLE_KEY=your_service_role_key_here
```

### 4. Database Setup

1. Go to your Supabase project dashboard
2. Navigate to **SQL Editor**
3. Copy and paste the contents of `database/schema.sql`
4. Run the SQL script to create all tables, functions, and RLS policies

## Database Schema

### Tables

1. **businesses** - Multi-tenant isolation

   - `id` (UUID, primary key)
   - `name` (text)
   - `created_at` (timestamp)

2. **products** - Product catalog

   - `id` (UUID, primary key)
   - `business_id` (UUID, foreign key to businesses)
   - `name` (text)
   - `stock` (integer) - Current stock level
   - `price` (decimal) - Price per unit
   - `created_at` (timestamp)

3. **customers** - Customer information

   - `id` (UUID, primary key)
   - `business_id` (UUID, foreign key to businesses)
   - `name` (text)
   - `email` (text)
   - `credit_limit` (decimal) - Maximum credit allowed
   - `current_balance` (decimal) - Current outstanding balance
   - `created_at` (timestamp)

4. **orders** - Order records

   - `id` (UUID, primary key)
   - `business_id` (UUID, foreign key to businesses)
   - `customer_id` (UUID, foreign key to customers)
   - `total_amount` (decimal)
   - `status` (text) - 'pending', 'completed', 'cancelled'
   - `created_at` (timestamp)
   - `updated_at` (timestamp)

5. **order_items** - Individual items in an order

   - `id` (UUID, primary key)
   - `order_id` (UUID, foreign key to orders)
   - `product_id` (UUID, foreign key to products)
   - `quantity` (integer)
   - `unit_price` (decimal) - Price at time of purchase
   - `subtotal` (decimal)

6. **transactions** - Credit transactions (purchases and payments)
   - `id` (UUID, primary key)
   - `business_id` (UUID, foreign key to businesses)
   - `customer_id` (UUID, foreign key to customers)
   - `order_id` (UUID, foreign key to orders, nullable)
   - `amount` (decimal) - Positive for purchases, negative for payments
   - `transaction_type` (text) - 'purchase' or 'payment'
   - `created_at` (timestamp)

### Key Features

- **Row Level Security (RLS)**: All tables have RLS policies ensuring businesses can only access their own data
- **Atomic Operations**: Purchase logic uses database transactions to ensure data consistency
- **Concurrency Handling**: Uses `SELECT FOR UPDATE` to prevent race conditions
- **Stock Validation**: Checks and decrements stock atomically
- **Credit Validation**: Checks and updates customer credit atomically

## Purchase Logic Implementation

### How It Works

1. **Validation Phase**:

   - Validates that all products belong to the same business
   - Checks stock availability for each product
   - Calculates total order amount
   - Validates customer has sufficient credit

2. **Atomic Transaction**:

   - Uses PostgreSQL transaction with `BEGIN` / `COMMIT`
   - Locks rows using `SELECT FOR UPDATE` to prevent concurrent modifications
   - Decrements product stock
   - Creates order and order items
   - Updates customer balance
   - Creates transaction record

3. **Concurrency Handling**:

   - `SELECT FOR UPDATE` locks rows during the transaction
   - If stock or credit is insufficient, transaction fails and rolls back
   - Multiple concurrent requests are serialized at the database level

4. **Multi-Tenant Isolation**:
   - All queries filter by `business_id`
   - RLS policies enforce tenant isolation at the database level
   - Service role key is used server-side to bypass RLS when needed (with explicit business_id filtering)

## API Endpoints

### POST `/api/purchase`

Process a purchase order.

**Request Body**:

```json
{
  "businessId": "uuid",
  "customerId": "uuid",
  "items": [
    {
      "productId": "uuid",
      "quantity": 2
    }
  ]
}
```

**Response**:

```json
{
  "success": true,
  "orderId": "uuid",
  "totalAmount": 100.0
}
```

### GET `/api/overdue-customers?businessId=uuid`

Get customers with unpaid balances older than 30 days.

**Response**:

```json
{
  "customers": [
    {
      "id": "uuid",
      "name": "John Doe",
      "email": "john@example.com",
      "currentBalance": 500.0,
      "oldestUnpaidDate": "2024-01-01T00:00:00Z"
    }
  ]
}
```

## Running the Project

1. Install dependencies:

```bash
npm install
```

2. Set up environment variables (see above)

3. Run database migrations (execute `database/schema.sql` in Supabase SQL Editor)

4. Start the development server:

```bash
npm run dev
```

## Testing

You can test the endpoints using curl or any API client:

```bash
# Process a purchase
curl -X POST http://localhost:3000/api/purchase \
  -H "Content-Type: application/json" \
  -d '{
    "businessId": "your-business-id",
    "customerId": "your-customer-id",
    "items": [{"productId": "your-product-id", "quantity": 1}]
  }'

# Get overdue customers
curl "http://localhost:3000/api/overdue-customers?businessId=your-business-id"
```

## Architecture Decisions

### Why PostgreSQL Transactions?

- Ensures atomicity: either all operations succeed or all fail
- Prevents partial updates that could leave data inconsistent
- Handles concurrency naturally with row-level locking

### Why SELECT FOR UPDATE?

- Locks rows during transaction to prevent race conditions
- Ensures stock and credit checks happen on current data
- Prevents double-spending or overselling

### Why RLS Policies?

- Database-level security for multi-tenant isolation
- Prevents accidental cross-tenant data access
- Works even if application logic has bugs

### Why Service Role Key Server-Side?

- Server-side operations need to bypass RLS for efficiency
- We still explicitly filter by business_id for safety
- Client-side code uses anon key with RLS protection
