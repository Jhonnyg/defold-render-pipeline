-- Each input listener tracks its own modifier state so dispatch order
-- between the camera, lighting controls and GUI does not matter.
local left = hash("sun_left_shift")
local right = hash("sun_right_shift")

return function(self, id, action)
	if id == left then
		self.left_shift = not action.released
	elseif id == right then
		self.right_shift = not action.released
	end
	return self.left_shift or self.right_shift
end
