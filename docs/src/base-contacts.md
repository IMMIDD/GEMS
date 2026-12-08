# Base Contact Model

GEMS is a discrete time simulation: time advances in ticks, one day by default.
All contacts and infections of one tick are computed before the next tick starts.

In each tick, GEMS goes through every infectious individual and the settings they belong to: those in their activity plan, the containers above those (e.g. the school year and school above a class), and the global setting if there is one.
In each setting, it draws the individual's contacts with that setting type's `contact_sampling_method`, by default uniformly among the setting's members.
Contacts between two non-infectious individuals are not simulated.
For each contact, the pathogen's `transmission_function` gives the infection probability: a fixed rate by default, or a custom function of e.g. `age` or `vaccinations`.

## Absent Members

A dead or removed member leaves the setting: a household of four with one death draws like a household of three.
A hospitalized, homebound or quarantined member, or a member of a closed setting, stays in it, but contacts drawn on them are dropped, not redrawn, and they spread nothing there: the others lose their contacts with them and don't meet each other more often.
Household quarantine and homebound individuals still meet their household.
A member at scale 0 or with an inactive entry is different: the others meet each other instead (see Contact Scales).

In a hierarchy, a closed class stays part of its school; its members neither meet nor infect anyone at school level.
`close!(school)` stops only the school-wide contacts, while `close!(school, sim)` also closes every setting below it.

## Contact Scales

A membership's scale is the share of each day someone is present in a setting, relative to a regular member (scale 1).
At scale 0.5, someone is present half the time: they draw half the contacts of a regular member, and while they are away, the others meet those present instead.
A grandchild at scale 0.1 in a couple's household leaves the couple almost all their contacts with each other.
A pair meets at the rate `r · s_i · s_j · E[1 / (1 + X)]`, with `r` the contact rate, `s_i` and `s_j` their scales, and `X` the number of other members present, each present with their scale up to 1.
A scale above 1 means always present, with proportionally more contacts with each member.
Contacts need someone to meet: a couple at scales 1 and 0.5 meets at half the rate, for both of them.
Someone working half-time in each of two offices has scale 0.5 in each.
In a setting above both offices, such as their department, their scales add up, capped at the larger of 1 and their largest scale, so they count as one regular member there.

Scales are shares of each day; switch entries off with `set_active!` for whole days away.
Scales, `rescale`, inactive entries and `set_scale!` make members absent, and the others meet those present instead.
Closures, quarantine, homebound and hospitalization drop the contacts drawn on a member, and the others lose them (see Absent Members).

This holds for every contact sampling method with a `contact_rate`, and for `RandomSampling`, the default for settings read without a method.
Each contact is drawn as the method draws, but only among those present: with `AgeBasedContactSampling`, contacts follow the age weights over the members present.
For a method of your own, GEMS gives up a contact after as many draws as there are other members, which matters only where those present carry little of the host's weight: if they carry `c` in `n` of it, a contact is lost with a chance of about `exp(-c)`.
Your own methods without a `contact_rate` still divide a member's contacts among all members, present or not, and keep each contact with the contact's scale; define `contact_rate` and `contact_rate_bound` to change that.
`ContactparameterSampling` and `RandomSampling` with `replace = false` also meet those present, exactly while a host's and a contact's scales multiply to at most 1; above that, contacts are met somewhat too rarely, which a larger `oversample` shrinks.
`AgeBasedContactSampling` with `replace = false`, and your own methods without replacement, divide contacts among all members.
GEMS warns once when a method that divides contacts among all members draws someone not fully present.

`AgeBasedContactSampling` sets a member's contact rate, at most twice its `contactparameter`, from the ages of all members of the setting, whatever their scale, active entry, closure or hospital state.
A member makes that many contacts while anyone it can draw is present, spread by age weight over those present; the rate is about the `contactparameter` unless a small group mixes ages.
For example, with weight 1 between children and 0.1 between a child and an adult, a child with one adult gets 0.18 times the `contactparameter`; add a sibling, even at scale 0 or with an inactive entry, and it gets 0.79 times, all with the adult.
To take someone out of the rate, remove them from the setting.

## Contact Counts

`contactparameter` is the expected number of contacts drawn per tick, with replacement: someone drawn twice gets two transmission trials.
With scales, it is the contacts of a regular member while someone else is present.
Contact rates do not change over time; for weekday or seasonal patterns, write a `ContactSamplingMethod` whose `contact_rate` depends on the tick, with a `contact_rate_bound` that covers all ticks.
