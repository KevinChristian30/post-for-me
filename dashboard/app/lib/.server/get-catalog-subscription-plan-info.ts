import type Stripe from "stripe";
import {
  getSubscriptionPlanInfo,
  type PlanInfo,
} from "./get-subscription-plan-info";
import { getPricingTier } from "./pricing-catalog";

export function getSubscriptionPlanIdentity(
  subscription: Stripe.Subscription | null,
) {
  if (!subscription) return getSubscriptionPlanInfo(null);

  const data = subscription.items.data.map((item) => {
    const product = item.price.product;
    return typeof product === "string"
      ? item
      : { ...item, price: { ...item.price, product: product.id } };
  });
  return getSubscriptionPlanInfo({
    ...subscription,
    items: { ...subscription.items, data },
  });
}

export async function getCatalogSubscriptionPlanInfo(
  subscription: Stripe.Subscription | null,
): Promise<PlanInfo> {
  const plan = getSubscriptionPlanIdentity(subscription);
  if (plan.isNewPricing && plan.productId) {
    const tier = await getPricingTier(plan.productId);
    return { ...plan, postLimit: tier?.posts ?? null };
  }
  return plan;
}

/** Catalog problems must not omit the plan type used for feed authorization. */
export async function getSubscriptionKeyPlanMetadata(
  subscription: Stripe.Subscription,
): Promise<Record<string, string>> {
  const plan = getSubscriptionPlanIdentity(subscription);
  const metadata: Record<string, string> = {
    plan_type: plan.isNewPricing
      ? "new_pricing"
      : plan.isLegacy
        ? "legacy"
        : "unknown",
  };
  if (plan.productId) metadata.plan_product_id = plan.productId;
  if (plan.planName) metadata.plan_name = plan.planName;
  if (plan.isNewPricing && plan.productId) {
    try {
      const tier = await getPricingTier(plan.productId);
      if (tier) metadata.plan_post_limit = String(tier.posts);
    } catch (error) {
      console.warn("Could not resolve post allowance for API key metadata", {
        productId: plan.productId,
        error,
      });
    }
  }
  return metadata;
}
