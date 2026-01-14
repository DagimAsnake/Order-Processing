# Quick Setup Guide

## Step 1: Create Supabase Project

1. Go to [https://supabase.com](https://supabase.com) and sign up/login
2. Click "New Project"
3. Fill in:
   - Project name: `order-processing` (or any name)
   - Database password: (save this securely)
   - Region: Choose closest to you

## Step 2: Get API Keys

1. In your Supabase project dashboard, go to **Settings** → **API**
2. Copy these values:
   - **Project URL**: `https://xxxxx.supabase.co`
   - **anon public key**:
   - **service_role secret key**

## Step 3: Set Environment Variables

Create a `.env.local` file in the project root:

```env
NEXT_PUBLIC_SUPABASE_URL=https://your-project-id.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=your_anon_key_here
SUPABASE_SERVICE_ROLE_KEY=your_service_role_key_here
```

Replace the values with your actual keys from Step 2.

## Step 4: Run Database Schema

1. In Supabase dashboard, go to **SQL Editor**
2. Click "New query"
3. Open `database/schema.sql` from this project
4. Copy the entire contents
5. Paste into SQL Editor
6. Click "Run" (or press Ctrl+Enter)
7. Wait for "Success" message

This creates:
- All tables (businesses, products, customers, orders, order_items, transactions)
- Indexes for performance
- Row Level Security policies
- Functions for processing purchases and querying overdue customers

## Step 5: Install Dependencies & Run

```bash
npm install
npm run dev
```

The server will start at `http://localhost:3000`

## Step 6: Test the API

### Test Purchase Endpoint

```bash
curl -X POST http://localhost:3000/api/purchase \
  -H "Content-Type: application/json" \
  -d '{
    "businessId": "your-business-id",
    "customerId": "your-customer-id",
    "items": [
      {"productId": "your-product-id", "quantity": 1}
    ]
  }'
```

### Test Overdue Customers Endpoint

```bash
curl "http://localhost:3000/api/overdue-customers?businessId=your-business-id"
```

## Optional: Add Sample Data

You can uncomment the sample data section at the bottom of `database/schema.sql` and run it to get test data.

Or manually insert data via Supabase dashboard:
1. Go to **Table Editor**
2. Create a business
3. Create products for that business
4. Create customers for that business
5. Use the IDs in your API calls

## Troubleshooting

### "Missing Supabase environment variables"
- Make sure `.env.local` exists in project root
- Check that variable names match exactly (case-sensitive)
- Restart the dev server after creating/updating `.env.local`

### "Function process_purchase does not exist"
- Make sure you ran the entire `database/schema.sql` script
- Check SQL Editor for any errors
- The function should appear in Supabase dashboard under **Database** → **Functions**

### "Customer not found or does not belong to business"
- Verify the `businessId` and `customerId` are correct
- Make sure the customer's `business_id` matches the `businessId` in the request

## Next Steps

- Read `README.md` for detailed documentation
- Read `docs/ARCHITECTURE.md` for design decisions
