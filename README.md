# Smart Queue – תור חכם

מערכת לניהול תורים ועומסים במרפאות.

**מצב הפרויקט:** תשתית בלבד. עדיין אין מסכים, עיצוב, התחברות או ניהול תורים.

**טכנולוגיות:** React, JavaScript, Vite, Supabase, CSS

## דרישות מקדימות

- Node.js בגרסה 22.12 ומעלה
- חשבון ופרויקט ב-[Supabase](https://supabase.com)

## התקנה

1. התקנת החבילות:

   ```bash
   npm install
   ```

2. יצירת קובץ `.env` מתוך הדוגמה:

   ```bash
   cp .env.example .env
   ```

3. מילוי הערכים בקובץ `.env`. שניהם מופיעים בהגדרות הפרויקט ב-Supabase:

   | משתנה | ערך |
   | --- | --- |
   | `VITE_SUPABASE_URL` | כתובת הפרויקט (Project URL) |
   | `VITE_SUPABASE_ANON_KEY` | המפתח הציבורי: `anon` או `publishable` |

   > אין להשתמש במפתח `service_role` או `secret`. כל משתנה שמתחיל ב-`VITE_` נחשף בדפדפן.

4. הקמת מסד הנתונים, לפי הסעיף הבא.

## הקמת מסד הנתונים

1. ב-Supabase, פתחו את **SQL Editor**.
2. הדביקו את כל התוכן של `supabase/migrations/20261202000000_initial_schema.sql` והריצו **פעם אחת**. אם יש שגיאה, שום שינוי לא נשמר.
3. צרו משתמש ראשון תחת **Authentication > Users**. הפרופיל שלו נוצר אוטומטית בתפקיד `patient`.
4. הפכו אותו למנהל ב-SQL Editor, עם כתובת האימייל שלו:

   ```sql
   update public.profiles
   set role = 'admin'
   where id = (select id from auth.users where email = 'YOUR_EMAIL');
   ```

## הרצה

| פקודה | פעולה |
| --- | --- |
| `npm run dev` | שרת פיתוח, בדרך כלל בכתובת http://localhost:5173 |
| `npm run build` | בניית גרסת הפצה לתיקיית `dist` |
| `npm run preview` | הצגת גרסת ההפצה מקומית |
| `npm run lint` | בדיקת איכות הקוד |

## מבנה הפרויקט

```text
src/
  components/   רכיבים משותפים
  pages/        מסכים
  services/     חיבור ל-Supabase ועדכונים בזמן אמת
  hooks/        React hooks
  utils/        פונקציות עזר
  styles/       קובצי CSS
supabase/
  migrations/   קובצי SQL של מסד הנתונים
```

## מסד הנתונים

| טבלה | תוכן | קשרים |
| --- | --- | --- |
| `departments` | מחלקות במרפאה | – |
| `profiles` | פרטי משתמש ותפקיד | משתמש ב-`auth.users`, ומחלקה לאיש צוות |
| `queues` | תורים של מחלקה | שייך ל-`departments` |
| `tickets` | מספר בתור של מטופל | שייך ל-`queues` ול-`profiles` |

### הרשאות (RLS)

| תפקיד | מחלקות ותורים | כרטיסי תור | פרופילים |
| --- | --- | --- | --- |
| לא מחובר | אין גישה | אין גישה | אין גישה |
| `patient` | צפייה | צפייה בשלו | צפייה ועדכון של עצמו |
| `staff` | צפייה, ועדכון תורים במחלקה שלו | צפייה ועדכון במחלקה שלו | עצמו, וצפייה במטופלי המחלקה |
| `admin` | ניהול מלא | ניהול מלא | צפייה ועדכון של כולם |

רק מנהל יכול לשנות תפקיד או מחלקה של משתמש.

## עדכונים בזמן אמת

הטבלאות `queues` ו-`tickets` מחוברות ל-Supabase Realtime. שימוש מתוך רכיב:

```jsx
import { useRealtimeTable } from '../hooks/useRealtimeTable.js'

useRealtimeTable('tickets', (payload) => console.log(payload), {
  filter: `queue_id=eq.${queueId}`,
})
```

משתמש מקבל הוספות ועדכונים רק עבור שורות שמותר לו לראות.
