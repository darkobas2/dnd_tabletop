class_name Caches3D
extends RefCounted

## Drops the shared meshes, textures, materials and figure scenes the 3D table keeps in static variables, so
## nothing is still held when the engine shuts down (Session calls it on exit).
static func release() -> void:
	TokenFigures.clear()
	TableLook3D._wood.clear()
	TableLook3D._pbr.clear()
	Walls3D._stone.clear()
	TreeMeshes._meshes.clear()
	TreeMeshes._shells.clear()
	KitDressing3D._pieces.clear()
	StandeeMiniature._disc_mesh = null
	StandeeMiniature._badge_materials.clear()
	StandeeMiniature._ring_materials.clear()
	StandeeMiniature.route = Callable()
	StandeeMiniature.ground = Callable()
	LivingParticles._flake_tex = null
	LivingParticles._glow_tex = null
	LivingParticles._firefly_tex = null
	LivingParticles._ash_tex = null
