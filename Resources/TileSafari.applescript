-- Args: left top right bottom (usable area to tile into) then left top right bottom of the whole display
-- (global coordinates, top-left origin). Only Safari windows on that display are touched.
-- Tiles up to 6 windows, 3 over 3.
-- With fewer than 6 windows, splits extra tabs out into their own windows first.
on run argv
	set L to (item 1 of argv) as integer
	set T to (item 2 of argv) as integer
	set R to (item 3 of argv) as integer
	set B to (item 4 of argv) as integer
	set screenBox to {(item 5 of argv) as integer, (item 6 of argv) as integer, (item 7 of argv) as integer, (item 8 of argv) as integer}
	with timeout of 60 seconds
		tell application "Safari" to activate -- windows report as not visible while Safari is hidden
		set ids to {}
		repeat 10 times
			set ids to my browserWindows(screenBox)
			if (count of ids) > 0 then exit repeat
			delay 0.1
		end repeat
		if (count of ids) is 0 then error "Safari has no windows on this display."
		set i to 1
		repeat while i ≤ (count of ids) and (count of ids) < 6
			set src to item i of ids
			tell application "Safari" to set n to count of tabs of window id src
			set pos to i
			repeat while n > 1 and (count of ids) < 6
				set newID to my splitSecondTab(src)
				set pos to pos + 1
				set ids to my insertAt(ids, pos, newID)
				set n to n - 1
			end repeat
			set i to pos + 1
		end repeat
		set total to count of ids
		if total > 6 then set total to 6
		repeat with k from 1 to total
			set c to (k - 1) mod 3
			set rw to (k - 1) div 3
			set x1 to L + ((R - L) * c) div 3
			set x2 to L + ((R - L) * (c + 1)) div 3
			set y1 to T + ((B - T) * rw) div 2
			set y2 to T + ((B - T) * (rw + 1)) div 2
			tell application "Safari"
				set bounds of window id (item k of ids) to {x1, y1, x2, y2}
				-- A second pass settles windows that were resized while crossing displays.
				set bounds of window id (item k of ids) to {x1, y1, x2, y2}
			end tell
		end repeat
		-- Bring the tiled windows in front of any other Safari windows.
		repeat with k from total to 1 by -1
			tell application "Safari" to set index of window id (item k of ids) to 1
		end repeat
		return total
	end timeout
end run

on browserWindows(box)
	set out to {}
	tell application "Safari"
		repeat with wid in (get id of windows)
			try
				set w to window id wid
				if visible of w and not miniaturized of w and (count of tabs of w) > 0 then
					set b to bounds of w
					set cx to ((item 1 of b) + (item 3 of b)) / 2
					set cy to ((item 2 of b) + (item 4 of b)) / 2
					if cx ≥ (item 1 of box) and cx < (item 3 of box) and cy ≥ (item 2 of box) and cy < (item 4 of box) then set end of out to (contents of wid)
				end if
			end try
		end repeat
	end tell
	return out
end browserWindows

on splitSecondTab(src)
	tell application "Safari"
		set oldIDs to id of windows
		make new document with properties {URL:"about:blank"}
		set newID to missing value
		repeat 30 times
			repeat with wid in (get id of windows)
				if (contents of wid) is not in oldIDs then set newID to contents of wid
			end repeat
			if newID is not missing value then exit repeat
			delay 0.1
		end repeat
		if newID is missing value then error "Safari didn't open a new window."
		try
			move tab 2 of window id src to end of tabs of window id newID
		end try
		repeat 20 times
			if (count of tabs of window id newID) > 1 then exit repeat
			delay 0.1
		end repeat
		if (count of tabs of window id newID) < 2 then
			close window id newID -- only holds our blank tab
			error "Safari wouldn't move a tab into its own window."
		end if
		close tab 1 of window id newID -- the blank placeholder
	end tell
	return newID
end splitSecondTab

on insertAt(lst, pos, v)
	set out to {}
	repeat with j from 1 to (count of lst)
		if j = pos then set end of out to v
		set end of out to item j of lst
	end repeat
	if pos > (count of lst) then set end of out to v
	return out
end insertAt
