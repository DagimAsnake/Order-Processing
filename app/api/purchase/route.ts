import { NextRequest, NextResponse } from 'next/server';
import { createSupabaseServerClient } from '@/lib/supabase';

/**
 * POST /api/purchase
 * 
 * Process a purchase order atomically.
 * 
 * This endpoint:
 * 1. Validates stock availability
 * 2. Validates customer credit limit
 * 3. Creates order and order items
 * 4. Updates product stock
 * 5. Updates customer balance
 * 6. Creates transaction record
 * 
 * All operations happen in a single database transaction to ensure consistency.
 */
export async function POST(request: NextRequest) {
  try {
    const body = await request.json();
    const { businessId, customerId, items } = body;

    // Validate input
    if (!businessId || !customerId || !items || !Array.isArray(items) || items.length === 0) {
      return NextResponse.json(
        { error: 'Missing required fields: businessId, customerId, and items array' },
        { status: 400 }
      );
    }

    // Validate items structure
    for (const item of items) {
      if (!item.productId || !item.quantity || item.quantity <= 0) {
        return NextResponse.json(
          { error: 'Each item must have productId and quantity > 0' },
          { status: 400 }
        );
      }
    }

    const supabase = createSupabaseServerClient();

    // Call the database function to process purchase atomically
    // This function handles all validation, stock updates, and balance updates in a transaction
    const { data, error } = await supabase.rpc('process_purchase', {
      p_business_id: businessId,
      p_customer_id: customerId,
      p_items: items.map((item: { productId: string; quantity: number }) => ({
        productId: item.productId,
        quantity: item.quantity,
      })),
    });

    if (error) {
      console.error('Purchase error:', error);
      
      // Handle specific error cases
      if (error.message.includes('not found')) {
        return NextResponse.json(
          { error: error.message },
          { status: 404 }
        );
      }
      
      if (error.message.includes('Insufficient stock') || 
          error.message.includes('exceed credit limit')) {
        return NextResponse.json(
          { error: error.message },
          { status: 400 }
        );
      }

      return NextResponse.json(
        { error: 'Failed to process purchase', details: error.message },
        { status: 500 }
      );
    }

    return NextResponse.json({
      success: true,
      orderId: data.orderId,
      totalAmount: parseFloat(data.totalAmount),
      newBalance: parseFloat(data.newBalance),
    });
  } catch (error) {
    console.error('Unexpected error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
