# Credit status before the quote goes out

For finance and sales leaders. A personal portfolio project with made-up data.

## The problem

Sales works in one system. Invoices, payments and collections live in the finance system. When the
two do not talk, a sales rep can offer a large discount to a customer who is already 60 days behind,
and the person chasing that customer cannot see the case in the sales system. When they talk badly,
a message sent twice counts a payment twice, or a late message marks a paid invoice as overdue.

## What changes for people

| Who | Today | With this |
|---|---|---|
| Sales rep | Learns about unpaid bills after the quote | Sees **Good**, **Watch** or **Hold** and the overdue amount on the account and the quote, and cannot edit them |
| Finance approver | Hears about risky deals by email | Gets an approval request for a quote to a Watch or Hold customer, or with a large discount. A Hold quote cannot be accepted without it |
| Collections agent | Works from a spreadsheet | Gets a case when an invoice goes overdue: first contact due in 4 working hours, resolution in 5 working days. It closes when the payment arrives |
| System owner | Finds failures when someone complains | Has one report of every message: applied, out of date, refused or failed, with the reason |

Finance sets the limits for Watch, Hold and discounts. Changing them needs no new code.

## What can go wrong, and what happens then

| Risk | What happens |
|---|---|
| The finance system sends a message again | It is recognised and changes nothing |
| Messages arrive in the wrong order | The older one is set aside. A paid invoice stays paid |
| A message names an unknown customer | It is refused, recorded and reported, never dropped silently |
| The credit information is a few seconds old | Accepted: messages are processed just after they arrive |
| The finance system stops sending | **Not detected.** A production rollout needs an alert and a daily comparison of balances |
| A customer goes on Hold after a quote was accepted | The next change to that quote is blocked, but nothing reopens it |

## Build or buy

Approvals, cases, service targets and work routing are standard features of the sales platform. They
are set up, not programmed, so administrators can change them. Custom code covers only taking in
the messages safely and working out the credit status.

Finance vendors may sell a ready-made connector. **Evaluate it first.** This project then
serves as the list of what any connector must pass: no double counting, correct order, the least
access it needs, and visible failures.

## Not covered

The finance system is simulated. Nothing is sent back to it. Product pricing and bundles are not
built.

## Decisions needed before real use

1. Which limits put a customer on Watch or Hold?
2. Should Watch also block acceptance, or only ask Finance?
3. Can the finance system number its messages per invoice and send the full open balance each time?
   The design depends on both.
