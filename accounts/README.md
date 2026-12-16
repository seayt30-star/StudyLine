# Setting up accounts (sign in with email)

Accounts are optional. Without them, each person's topics stay on their own Mac and in the
Notes app. With accounts, topics are also saved under the person's email, so they can sign in on
another Mac and get them back.

Accounts use **Supabase**. Its free plan covers a lot of users. You set this up once, as the
person publishing Study Helper.

1. Make a free account at supabase.com and create a new project.
2. In the project, open **SQL Editor** → **New query**. Paste in everything from `setup.sql`, then
   click **Run**.
3. Open **Authentication → Sign In / Providers → Email**:
   - Keep **Confirm email** on, so people have to prove the email is theirs.
   - Set the minimum password length to **10**.
   - Turn on **Prevent use of leaked passwords**, if your plan includes it.
4. Open **Project Settings → API** and copy the **Project URL** and the **anon / publishable** key.
5. Paste both into `Sources/Config.swift` (`supabaseURL` and `supabaseAnonKey`), then build the app again.

The anon key is designed to be public, and it's fine for it to be in this repository. What keeps
each person's data private is the row-level security from step 2. **Never** put the
`service_role` / secret key in the app or this repository.
