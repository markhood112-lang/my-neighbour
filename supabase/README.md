# MY Neighbour — Supabase Database

## Member Profile Foundation

The member-profile migration establishes the first database foundation for MY Neighbour.

### Registration rules

- A member profile is created automatically when a new Supabase Auth account is created.
- Members become active immediately after successful registration.
- Email confirmation is not required for access, subject to the Supabase Auth configuration.
- Members must be at least 18 years old. The database enforces this using the Africa/Lagos date.
- Every member receives a unique membership number in the format `MN-000001`.
- New accounts receive the `member` role.
- Signup metadata cannot assign administrative privileges.

### Profile privacy and security

- Members can read their own protected profile.
- Public profile information must be returned through an authorised, privacy-controlled function.
- Date of birth, email address and phone number must not be exposed through public profile lookup.
- Phone numbers are normalised to Nigerian `+234` format.
- Phone numbers are not considered verified until a separate verification process confirms them.
- Direct member changes to protected database fields are restricted.

### Existing database foundation

The existing member-profile migration is the starting point for future MY Neighbour features.

New features, including MY Neighbour Connect, must reuse the existing `member_profiles.user_id` relationship. Do not create a second registration or member-profile system.

### Before applying database changes

1. Confirm the correct MY Neighbour Supabase project.
2. Take an encrypted database backup.
3. Review the complete SQL migration.
4. Obtain explicit Owner approval.
5. Apply changes in a controlled sequence.
6. Test registration, login, privacy, permissions and existing member records.

No database migration should be applied without the Owner's approval.
