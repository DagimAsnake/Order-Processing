import { NextRequest, NextResponse } from 'next/server';
import { createSupabaseServerClient } from '@/lib/supabase';

/**
 * Type for customer data returned from get_overdue_customers database function
 */
interface OverdueCustomerFromDB {
  id: string;
  name: string;
  email: string;
  current_balance: string | number;
  credit_limit: string | number;
  oldest_unpaid_date: string;
  days_overdue: number;
}

/**
 * GET /api/overdue-customers?businessId=uuid
 *
 * Returns customers with unpaid balances older than 30 days.
 *
 * A customer is considered overdue if:
 * - They have a current_balance > 0
 * - Their oldest unpaid transaction (purchase) is more than 30 days old
 */
export async function GET(request: NextRequest) {
  try {
    const searchParams = request.nextUrl.searchParams;
    const businessId = searchParams.get('businessId');

    if (!businessId) {
      return NextResponse.json(
        { error: 'Missing required parameter: businessId' },
        { status: 400 }
      );
    }

    const supabase = createSupabaseServerClient();

    // Use the database function to get overdue customers in a single efficient query
    const { data, error } = await supabase.rpc('get_overdue_customers', {
      p_business_id: businessId,
    });

    if (error) {
      console.error('Query error:', error);
      return NextResponse.json(
        { error: 'Failed to query overdue customers', details: error.message },
        { status: 500 }
      );
    }

    // Transform the data to match the expected response format
    const customers = (data || []).map((customer: OverdueCustomerFromDB) => ({
      id: customer.id,
      name: customer.name,
      email: customer.email,
      currentBalance: parseFloat(String(customer.current_balance)),
      creditLimit: parseFloat(String(customer.credit_limit)),
      oldestUnpaidDate: customer.oldest_unpaid_date,
      daysOverdue: customer.days_overdue,
    }));

    return NextResponse.json({
      customers,
    });
  } catch (error) {
    console.error('Unexpected error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
