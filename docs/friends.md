# Friends purchases

`FRIENDS_ENABLED` is disabled unless its value is exactly `true`. Set the Railway service variable `FRIENDS_ENABLED=true` to open Donation and Friends membership purchases, and remove it or set it to `false` to close new purchases. Redeploy or restart the service after changing the variable. Existing Order, Product, and Payment history remains visible.

With the flag off, Admins can add and remove preview Products only in their own draft Order. Orders containing either Friends Product cannot be submitted or paid until the flag is enabled. User purchase forms remain hidden and their routes return 404.

Tier order and prices in cents are defined in `config/friends/prices.yml` and exposed through `FriendsProgram::TIERS`. Version 1 physical benefits are in `config/friends/benefits/v1.yml`. Change tier prices centrally before rollout; submitted paid Orders keep their stored Product prices. To change promised benefits after purchases have been submitted, add a new version file and update `FriendsProgram::CURRENT_BENEFITS_VERSION`. Keep old version files unchanged so historical memberships retain their original package. Draft memberships refresh to the current version before checkout.

Donation amounts are stored only as `Product.price_cents`. Recognition preferences are stored on the Donation or FriendMembership and can be corrected by Admins on Participant details. Financial fields cannot be edited from those forms.
