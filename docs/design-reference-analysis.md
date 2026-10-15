# Design Reference Analysis

## Reference Application
**ohyes** — A home services mobile application

## Visual Analysis

### Color System

| Token | Dark Theme | Light Theme | Notes |
|-------|-----------|-------------|-------|
| Background | Deep navy-black (#0B0F1A) | Clean white (#FFFFFF) | High contrast base |
| Surface | Dark navy (#141B2D) | Soft blue-white (#F0F4FF) | Cards, containers |
| Surface elevated | Slightly lighter navy (#1C2438) | White (#FFFFFF) | Elevated cards |
| Primary | Royal blue (#1A7FE8) | Royal blue (#1A7FE8) | Consistent across themes |
| Primary container | Blue with transparency | Light blue (#E3F2FD) | Icon backgrounds, chips |
| On primary | White (#FFFFFF) | White (#FFFFFF) | Text/icons on primary |
| Text primary | White (#FFFFFF) | Dark navy (#0B0F1A) | Main text |
| Text secondary | Muted blue-gray (#8B95A8) | Medium gray (#5F6B7A) | Supporting text |
| Accent gradient | Blue gradient (left-right) | Blue gradient (left-right) | Hero cards, banners |

### Typography
- **Font style**: Clean, modern sans-serif (appears to be similar to Inter or SF Pro)
- **Heading weight**: Bold (700) — used for section titles
- **Subheading weight**: Semibold (600) — card titles
- **Body weight**: Regular (400) — descriptions
- **Caption weight**: Regular (400) — smaller labels
- **Size scale**: Appears to follow 12/14/16/18/20/24/28px hierarchy
- **Letter spacing**: Slightly tight on headings, normal on body

### Border & Divider Treatment
- **Borders**: Virtually none — separation through background contrast
- **Dividers**: Not prominent; spacing creates visual separation
- **Card borders**: None in dark theme; subtle in light theme
- **Input borders**: Subtle outline or filled style

### Corner Radius
- **Cards**: Large radius (~16-20px)
- **Search bar**: Fully rounded pill shape (~24px)
- **Buttons**: Fully rounded or large radius
- **Icon containers**: Fully circular
- **Bottom nav**: Rounded top corners (~20px)
- **Hero banner**: Large radius (~16px)

### Button Appearance
- **Primary**: Filled with primary blue, rounded/pill shape
- **Icon buttons**: Circular, primary blue fill
- **FAB**: Elevated, circular, larger than nav icons, primary blue
- **Text buttons**: No visible border, primary color text

### Spacing & Layout
- **Horizontal padding**: ~16-20px from screen edge
- **Section spacing**: ~24-32px between major sections
- **Grid**: 4-column grid for icon services
- **Card internal padding**: ~16px
- **Icon grid gap**: ~12-16px between icons
- **Bottom nav height**: ~64-72px with extra space for FAB

### Shadow & Elevation
- **Minimal shadows** — elevation communicated through background color contrast
- **FAB**: Subtle shadow/glow to create elevation above bottom nav
- **Cards**: No visible drop shadow in dark theme; very subtle in light
- **Overall**: Flat design with depth from color, not shadows

### Icon Style
- **Service icons**: Outlined/linear style, single color (blue/white)
- **Navigation icons**: Outlined, consistent stroke width
- **Inside circular containers**: ~48-56px container, ~24px icon
- **Consistency**: All icons use the same visual weight

### Overall Visual Mood
- **Trustworthy** — blue is universally associated with trust
- **Premium** — dark theme feels high-end, clean spacing
- **Modern** — rounded corners, minimal borders, contemporary typography
- **Approachable** — not corporate or intimidating
- **Organized** — clear visual hierarchy, scannable layout

## Translation to Udhar Book

### What to Adopt (Inspired By)
1. Royal blue as primary trust color → appropriate for financial app
2. Dark theme as default with light theme option
3. Large rounded corners (16-20px) for cards
4. Circular icon containers for quick actions
5. Bottom navigation with elevated center FAB → perfect for AI input trigger
6. Minimal borders, separation through color contrast
7. Clean sans-serif typography (Inter)
8. Generous spacing and breathing room
9. Pill-shaped inputs and search bars
10. Gradient blue for hero/highlight cards

### What NOT to Copy
1. Service grid layout (not relevant to finance)
2. Hero banner with image (Udhar Book uses AI input instead)
3. "Deals of the day" section
4. Location selector
5. Brand logo/mark
6. Specific icon designs
7. Exact color hex values (will be tuned for financial context)

### Udhar Book Design Interpretation
- **Primary**: Slightly deeper, more trustworthy blue (financial trust)
- **Success/positive**: Green tones for money received, income
- **Warning**: Amber for upcoming due dates
- **Error/overdue**: Red-coral for overdue payments, debts
- **Neutral**: Blue-gray for informational content
- **AI accent**: A subtle teal or cyan to distinguish AI interactions
- **Center FAB**: Opens AI natural-language input (the core feature)
- **Hero area**: Natural-language input prompt instead of banner image
- **Icon grid**: Financial quick actions (Record Debt, Split Expense, etc.)
- **Cards**: Financial summary cards with color-coded indicators

## Design Token Preview (To Be Finalized in Phase 3)

```
Primary:        #1565C0 (deeper royal blue)
Primary Light:  #1E88E5
Primary Dark:   #0D47A1
Surface Dark:   #0F1419
Surface:        #1A2332  
Surface Light:  #243044
Background:     #0A0E14
Success:        #2E7D32 → #4CAF50
Warning:        #E65100 → #FF9800
Error:          #C62828 → #EF5350
Text Primary:   #FFFFFF (dark) / #0F1419 (light)
Text Secondary: #7B8FA3
```

These are preliminary and will be refined when building the actual design system in Phase 3.
