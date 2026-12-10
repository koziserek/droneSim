//! Static collision geometry: the ground and whatever the track is built
//! from. Queried by the sim every step, so it lives in the core and never
//! touches the game engine's physics.

use glam::{Quat, Vec3};
use parry3d::bounding_volume::Aabb;
use parry3d::math::Pose;
use parry3d::query::{self, Ray};
use parry3d::shape::{Ball, Cuboid, HalfSpace, Shape, TriMesh};

/// Where a sphere touches the world.
#[derive(Clone, Copy, Debug)]
pub struct Hit {
    /// Unit normal of the obstacle's surface, pointing at the sphere.
    pub normal: Vec3,
    /// How far the sphere has sunk into the obstacle, m.
    pub depth: f32,
}

struct Solid {
    shape: Box<dyn Shape>,
    pose: Pose,
    /// World-space bounds for a cheap first rejection; `None` for unbounded shapes.
    bounds: Option<Aabb>,
}

#[derive(Default)]
pub struct World {
    solids: Vec<Solid>,
}

impl World {
    /// Nothing but level ground at y = 0.
    pub fn flat_ground() -> Self {
        let mut world = Self::default();
        world.add_ground(0.0);
        world
    }

    /// Infinite level ground at the given height.
    pub fn add_ground(&mut self, height: f32) {
        self.solids.push(Solid {
            shape: Box::new(HalfSpace::new(Vec3::Y)),
            pose: Pose::from_translation(Vec3::new(0.0, height, 0.0)),
            bounds: None,
        });
    }

    /// A solid box with the given full `size`, centred on `center`.
    pub fn add_box(&mut self, center: Vec3, rotation: Quat, size: Vec3) {
        self.add_bounded(
            Box::new(Cuboid::new(size * 0.5)),
            Pose::from_parts(center, rotation),
        );
    }

    /// A triangle mesh in world coordinates: every three vertices are one
    /// triangle. Degenerate input is ignored and reported as `false`.
    pub fn add_triangles(&mut self, vertices: Vec<Vec3>) -> bool {
        let indices: Vec<[u32; 3]> = (0..vertices.len() as u32 / 3)
            .map(|i| [3 * i, 3 * i + 1, 3 * i + 2])
            .collect();
        if indices.is_empty() {
            return false;
        }
        match TriMesh::new(vertices, indices) {
            Ok(mesh) => {
                self.add_bounded(Box::new(mesh), Pose::IDENTITY);
                true
            }
            Err(_) => false,
        }
    }

    fn add_bounded(&mut self, shape: Box<dyn Shape>, pose: Pose) {
        let bounds = Some(shape.compute_aabb(&pose));
        self.solids.push(Solid {
            shape,
            pose,
            bounds,
        });
    }

    /// Distance straight down from `point` to the nearest surface, if there
    /// is one within `reach`.
    pub fn clearance_below(&self, point: Vec3, reach: f32) -> Option<f32> {
        let ray = Ray::new(point, Vec3::NEG_Y);
        let mut nearest: Option<f32> = None;
        for solid in &self.solids {
            if let Some(b) = &solid.bounds {
                let outside = point.x < b.mins.x
                    || point.x > b.maxs.x
                    || point.z < b.mins.z
                    || point.z > b.maxs.z
                    || point.y < b.mins.y
                    || point.y - reach > b.maxs.y;
                if outside {
                    continue;
                }
            }
            if let Some(d) = solid.shape.cast_ray(&solid.pose, &ray, reach, true) {
                nearest = Some(nearest.map_or(d, |n| n.min(d)));
            }
        }
        nearest
    }

    /// Every obstacle a sphere overlaps, appended to `hits`.
    pub fn sphere_hits(&self, center: Vec3, radius: f32, hits: &mut Vec<Hit>) {
        let ball = Ball::new(radius);
        let ball_pose = Pose::from_translation(center);
        for solid in &self.solids {
            if let Some(b) = &solid.bounds {
                let reach = Vec3::splat(radius);
                if center.cmplt(b.mins - reach).any() || center.cmpgt(b.maxs + reach).any() {
                    continue;
                }
            }
            if let Ok(Some(c)) =
                query::contact(&solid.pose, solid.shape.as_ref(), &ball_pose, &ball, 0.0)
            {
                if c.dist < 0.0 {
                    hits.push(Hit {
                        normal: c.normal1,
                        depth: -c.dist,
                    });
                }
            }
        }
    }
}
