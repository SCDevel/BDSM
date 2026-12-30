#pragma once

/** The BDSM button in the level editor's toolbar. */
namespace BDSMMenu
{
	void Add();
	void Remove();

	/** Shows a short message in the corner. */
	void Notify(const FText& Text, bool bGood);
}
