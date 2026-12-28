# Confirming phone numbers with WhatsApp

People send Campus Market a one-time code from their own WhatsApp. The `whatsapp-check` function
receives the message and confirms the number it came from. Receiving messages is free.

It is off until `site_settings` is filled in:

| Setting | Meaning |
| --- | --- |
| `check_number` | Our WhatsApp number, digits only, such as `260971234567`. Empty hides the feature. |
| `required` | `true` means nobody can post or review until their number is confirmed. Logging in never needs it. |

## Setup

1. Get a phone number that is not on WhatsApp, and register it in a Meta developer app with WhatsApp.
2. In Supabase, Edge Functions, Secrets, add `META_APP_SECRET` (from the Meta app) and `META_VERIFY_TOKEN` (any long random text).
3. In the Meta app, set the webhook address to `https://frjipclllzoklzwggmmv.supabase.co/functions/v1/whatsapp-check`,
   enter the same verify token, and subscribe to `messages`.
4. Try it with `required` still off: `update public.site_settings set check_number = '260...';`
   then Profile, Edit my details, Confirm on WhatsApp.
5. When that works: `update public.site_settings set required = true;`

To switch it off: `update public.site_settings set required = false, check_number = null;`

Known limit: WhatsApp can hide the number of someone who uses a WhatsApp username. They are told to use another number.

# Reports

Reports are in the `reports` table in Supabase. Tick `handled` once you have dealt with one.
