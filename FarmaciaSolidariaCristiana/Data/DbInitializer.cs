using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using FarmaciaSolidariaCristiana.Models;
using FarmaciaSolidariaCristiana.Helpers;

namespace FarmaciaSolidariaCristiana.Data
{
    public static class DbInitializer
    {
        public static async Task Initialize(IServiceProvider serviceProvider)
        {
            var roleManager = serviceProvider.GetRequiredService<RoleManager<IdentityRole>>();
            var context = serviceProvider.GetRequiredService<ApplicationDbContext>();

            // Ensure database is created
            await context.Database.MigrateAsync();

            // Create roles
            string[] roleNames = { "Admin", "Farmaceutico", "Viewer", "ViewerPublic", "ViewerPublicPlus" };
            foreach (var roleName in roleNames)
            {
                var roleExist = await roleManager.RoleExistsAsync(roleName);
                if (!roleExist)
                {
                    await roleManager.CreateAsync(new IdentityRole(roleName));
                }
            }

            // SEGURIDAD: no se crea ni se restablece ningún usuario administrador
            // en el arranque. El primer administrador debe crearse fuera del código,
            // mediante un procedimiento controlado y con una credencial no versionada.

            // Seed Sponsors
            if (!await context.Sponsors.AnyAsync())
            {
                var sponsors = new List<Sponsor>
                {
                    new Sponsor { Name = "ACAA", Description = "Asociación Cubana de Artesanos Artistas", LogoPath = "/images/sponsors/acaa.png", IsActive = true, DisplayOrder = 1, CreatedDate = CubaTime.Now },
                    new Sponsor { Name = "Adriano Solidaire", Description = "Adriano Solidario", LogoPath = "/images/sponsors/adranosolidaire.png", IsActive = true, DisplayOrder = 2, CreatedDate = CubaTime.Now },
                    new Sponsor { Name = "Apotheek", Description = "Apotheek Peeters Herent, Bélgica", LogoPath = "/images/sponsors/apotheek.png", IsActive = true, DisplayOrder = 3, CreatedDate = CubaTime.Now },
                    new Sponsor { Name = "HSF", Description = "Hospital Sans Frontière", LogoPath = "/images/sponsors/hsf.JPG", IsActive = true, DisplayOrder = 4, CreatedDate = CubaTime.Now },
                    new Sponsor { Name = "Farmacia Janeiro", Description = "Farmacia Janeiro, Portugal", LogoPath = "/images/sponsors/janeiro.png", IsActive = true, DisplayOrder = 5, CreatedDate = CubaTime.Now },
                    new Sponsor { Name = "Sutures Medical", Description = "Aip Medical, Bélgica", LogoPath = "/images/sponsors/suturesmedical.png", IsActive = true, DisplayOrder = 6, CreatedDate = CubaTime.Now }
                };
                
                context.Sponsors.AddRange(sponsors);
                await context.SaveChangesAsync();
            }
        }
    }
}
