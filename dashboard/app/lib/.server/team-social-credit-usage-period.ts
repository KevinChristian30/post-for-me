import type { Database } from "./database.types";

// Supabase's SQL RETURNS TABLE generator does not preserve nullable columns.
export type QuickstartXUsage = Omit<
  Database["public"]["Functions"]["get_current_x_credit_usage"]["Returns"][number],
  "total_limit" | "link_limit"
> & {
  total_limit: number | null;
  link_limit: number | null;
};
