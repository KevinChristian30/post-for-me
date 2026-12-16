import { stripe } from "./stripe";
import { getSubscriptionPlanIdentity } from "./get-catalog-subscription-plan-info";

export async function customerHasLegacyPlan(
  stripeCustomerId: string | null | undefined,
) {
  if (!stripeCustomerId) {
    return false;
  }

  const subscriptions = await stripe.subscriptions.list({
    customer: stripeCustomerId,
    status: "active",
  });

  return subscriptions.data.some(
    (subscription) => getSubscriptionPlanIdentity(subscription).isLegacy,
  );
}
