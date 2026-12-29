/// The default rehearsal. `$c1`, `$c2` are champions and `$a1`...`$a14` augment names, drawn per run.
enum RehearsalScript {
    static let champions = 2
    static let augments = 14
    /// `$l1`...: other champions with short one-word names, for the mock lobby.
    static let lobbyChampions = 7

    static let standard = """
    section Cold launch, no game
    size 1280x720
    scene combat
    api refuse
    expect phase=noGame overlay=hidden within=8 hold=6

    section Champion select: lobby appears
    lobby show $c1 | $l1 | $l2 | $l3 | $l4 ; $l5 | $l6
    expect-lobby shown names=$c1|$l1|$l2|$l3|$l4|$l5|$l6 within=10 hold=3

    section Champion select: a swap
    lobby show $c1 | $l1 | $l2 | $l3 | $l5 ; $l4 | $l7
    expect-lobby shown names=$c1|$l1|$l2|$l3|$l5|$l4|$l7 within=8 hold=2

    section Champion select: empty bench
    lobby show $c1 | $l1 | $l2 | $l3 | $l5 ;
    expect-lobby shown names=$c1|$l1|$l2|$l3|$l5 within=8 hold=2

    section Champion select: client not in front
    lobby front no
    expect-lobby hidden within=1 hold=3
    lobby front yes
    expect-lobby shown within=8

    section Champion select: cancelled
    lobby page $l1 | $l2 | $l3
    expect-lobby hidden within=10 hold=4

    section Champion select: handoff to the game
    lobby show $c1 | $l1 | $l2 | $l3 | $l4 ; $l5 | $l6
    expect-lobby shown within=10

    section API trouble before a game
    api timeout
    expect phase=noGame overlay=hidden within=8 hold=3
    api malformed
    expect phase=loading overlay=hidden within=8 hold=2
    expect-lobby hidden within=1 hold=2
    api http 404
    expect phase=loading overlay=hidden within=8 hold=2

    section Game start
    api game champion=$c1 level=1
    expect phase=inGame overlay=hidden within=8 hold=2
    expect-lobby hidden within=1
    lobby close

    section Shop, scoreboard and combat show nothing
    scene shop
    expect phase=inGame overlay=hidden within=1 hold=5
    scene scoreboard $a1 ; $a2 | $a3
    expect phase=inGame overlay=hidden within=1 hold=5
    scene combat
    expect phase=inGame overlay=hidden within=1 hold=3

    section Offer at level 3
    level 3
    scene picker $a1 | $a2 | $a3
    expect phase=picker overlay=shown champion=$c1 within=8 hold=2

    section Four cards and one reroll
    scene picker $a1 | $a2 | $a3 | $a4
    expect phase=picker overlay=shown within=4
    scene picker $a1 | $a2 | $a3 | $a5
    expect phase=picker overlay=shown within=4
    scene picker $a1 | $a2 | $a3
    expect phase=picker overlay=shown within=4

    section Window move and resize
    move 60,-40
    expect phase=picker overlay=shown within=3
    size 1440x900
    expect phase=picker overlay=shown within=4 hold=1

    section Single-card reroll
    scene picker $a1 | $a4 | $a3
    expect phase=picker overlay=shown within=4 hold=1

    section Reroll with a late, out-of-order reading
    delay-reading 6.5
    scene picker $a5 | $a4 | $a3
    expect phase=picker overlay=shown within=10 hold=4

    section One unreadable card
    scene unreadable 1 $a5 | $a6 | $a3
    expect phase=picker overlay=shown within=4 hold=1
    scene picker $a5 | $a6 | $a3
    expect phase=picker overlay=shown within=4

    section Game not in front
    front no
    expect overlay=hidden within=1 hold=3
    front yes
    expect phase=picker overlay=shown within=4

    section Screen Recording missing
    permission missing
    expect phase=inGame overlay=hidden within=4 hold=2
    permission normal
    expect phase=picker overlay=shown within=8

    section Selection
    scene combat
    expect phase=inGame overlay=hidden within=4 hold=3

    section Offer at level 7, API drop inside the grace window
    level 7
    scene picker $a7 | $a8 | $a9
    expect phase=picker overlay=shown within=8
    api timeout
    expect phase=picker overlay=shown within=1 hold=5
    api resume
    expect phase=picker overlay=shown within=1 hold=3
    scene combat
    expect phase=inGame overlay=hidden within=4

    section Long quiet stretch, then an offer at level 11
    expect phase=inGame overlay=hidden within=1 hold=62
    level 11
    scene picker $a10 | $a11 | $a12
    expect phase=picker overlay=shown within=12 hold=1

    section API gone beyond the grace window
    api refuse
    expect phase=noGame overlay=hidden within=18 hold=3

    section Next game, another champion
    scene combat
    api game champion=$c2 level=1
    expect phase=inGame overlay=hidden within=8 hold=3
    level 3
    scene picker $a13 | $a2 | $a14
    expect phase=picker overlay=shown champion=$c2 within=8 hold=1

    section Window 1024x768
    size 1024x768
    scene picker $a3 | $a7 | $a1
    expect phase=picker overlay=shown within=5 hold=1

    section Window 1720x720
    size 1720x720
    scene picker $a9 | $a5 | $a11
    expect phase=picker overlay=shown within=5 hold=1

    section Window 1920x1080
    size? 1920x1080
    scene picker $a2 | $a10 | $a6
    expect phase=picker overlay=shown within=5 hold=1

    size 1280x720
    section Same offer with purchases and confirmed picks
    scene picker Eureka | Heavy Hitter | Blade Waltz
    expect phase=picker overlay=shown within=5
    check-fit

    section Match end
    scene combat
    expect phase=inGame overlay=hidden within=5
    api refuse
    expect phase=noGame overlay=hidden within=18 hold=2
    """
}
