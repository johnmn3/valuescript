/* n-body — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE.
 *
 * Five bodies (Sun, Jupiter, Saturn, Uranus, Neptune) with the
 * published initial conditions; offset the Sun's momentum; print
 * the system energy, advance N steps of dt = 0.01, print the
 * energy again, both at 9 decimals.
 *
 * FLOAT PROTOCOL (the row rule): every port performs the same
 * operations in the same order — pairs i<j ascending, distances
 * and magnitudes in the expression shapes written here, energy
 * summed bodies-then-pairs. Documented tolerance for this row
 * (|diff| <= 1e-9 relative) is the backstop; results are expected
 * to agree at full printed precision.
 */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>

#define PI 3.141592653589793
#define SOLAR_MASS (4.0 * PI * PI)
#define DAYS_PER_YEAR 365.24
#define NB 5

typedef struct { double x, y, z, vx, vy, vz, mass; } Body;

static Body bodies[NB];

static void init(void) {
    bodies[0] = (Body){0, 0, 0, 0, 0, 0, SOLAR_MASS};
    bodies[1] = (Body){4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01,
                       1.66007664274403694e-03, 7.69901118419740425e-03, -6.90460016972063023e-05,
                       9.54791938424326609e-04 * SOLAR_MASS};
    bodies[2] = (Body){8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01,
                       -2.76742510726862411e-03, 4.99852801234917238e-03, 2.30417297573763929e-05,
                       2.85885980666130812e-04 * SOLAR_MASS};
    bodies[3] = (Body){1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01,
                       2.96460137564761618e-03, 2.37847173959480950e-03, -2.96589568540237556e-05,
                       4.36624404335156298e-05 * SOLAR_MASS};
    bodies[4] = (Body){1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01,
                       2.68067772490389322e-03, 1.62824170038242295e-03, -9.51592254519715870e-05,
                       5.15138902046611451e-05 * SOLAR_MASS};
    for (int i = 1; i < NB; i++) {
        bodies[i].vx *= DAYS_PER_YEAR;
        bodies[i].vy *= DAYS_PER_YEAR;
        bodies[i].vz *= DAYS_PER_YEAR;
    }
    /* offset momentum onto the Sun */
    double px = 0.0, py = 0.0, pz = 0.0;
    for (int i = 0; i < NB; i++) {
        px += bodies[i].vx * bodies[i].mass;
        py += bodies[i].vy * bodies[i].mass;
        pz += bodies[i].vz * bodies[i].mass;
    }
    bodies[0].vx = -px / SOLAR_MASS;
    bodies[0].vy = -py / SOLAR_MASS;
    bodies[0].vz = -pz / SOLAR_MASS;
}

static void advance(double dt) {
    for (int i = 0; i < NB; i++) {
        for (int j = i + 1; j < NB; j++) {
            double dx = bodies[i].x - bodies[j].x;
            double dy = bodies[i].y - bodies[j].y;
            double dz = bodies[i].z - bodies[j].z;
            double d2 = dx * dx + dy * dy + dz * dz;
            double mag = dt / (d2 * sqrt(d2));
            bodies[i].vx -= (dx * bodies[j].mass) * mag;
            bodies[i].vy -= (dy * bodies[j].mass) * mag;
            bodies[i].vz -= (dz * bodies[j].mass) * mag;
            bodies[j].vx += (dx * bodies[i].mass) * mag;
            bodies[j].vy += (dy * bodies[i].mass) * mag;
            bodies[j].vz += (dz * bodies[i].mass) * mag;
        }
    }
    for (int i = 0; i < NB; i++) {
        bodies[i].x += dt * bodies[i].vx;
        bodies[i].y += dt * bodies[i].vy;
        bodies[i].z += dt * bodies[i].vz;
    }
}

static double energy(void) {
    double e = 0.0;
    for (int i = 0; i < NB; i++) {
        e += 0.5 * bodies[i].mass *
             (bodies[i].vx * bodies[i].vx + bodies[i].vy * bodies[i].vy + bodies[i].vz * bodies[i].vz);
        for (int j = i + 1; j < NB; j++) {
            double dx = bodies[i].x - bodies[j].x;
            double dy = bodies[i].y - bodies[j].y;
            double dz = bodies[i].z - bodies[j].z;
            e -= (bodies[i].mass * bodies[j].mass) / sqrt(dx * dx + dy * dy + dz * dz);
        }
    }
    return e;
}

int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 1000;
    init();
    printf("%.9f\n", energy());
    for (long i = 0; i < n; i++) advance(0.01);
    printf("%.9f\n", energy());
    return 0;
}
