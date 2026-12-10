# Supabase database setup

The SQL migration in this folder is the first MY Neighbour member-profile foundation.

## Important
- The migration is stored in GitHub for review. It has not been run against Supabase.
- Do not paste it into a live project until the Owner has reviewed and approved it.
- It creates a member profile only after Supabase confirms the member's email.
- It enforces the minimum age on the database side using Africa/Lagos date.
- It assigns permanent membership numbers in the form MN-000001.
- New accounts receive the Member role and Pending membership status. Signup metadata cannot assign an admin role.
- Members can read only their own profile. Direct member writes are blocked.
- Phone numbers are normalized to Nigerian +234 format. A phone number is not treated as verified by this migration.

## Before applying
1. Confirm the Supabase project is the MY Neighbour project.
2. Take a database backup.
3. Review the SQL and confirm the current Auth configuration.
4. Apply only after explicit Owner approval.
5. Test email confirmation, duplicate usernames, under-18 dates, invalid phone numbers, and profile privacy before using real members.

This is a foundation only. Profile editing, public profile views, admin verification actions, and phone OTP verification are separate later steps.
