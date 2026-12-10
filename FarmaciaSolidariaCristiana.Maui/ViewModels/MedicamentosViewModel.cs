using System.Collections.ObjectModel;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using FarmaciaSolidariaCristiana.Maui.Helpers;
using FarmaciaSolidariaCristiana.Maui.Models;
using FarmaciaSolidariaCristiana.Maui.Services;

namespace FarmaciaSolidariaCristiana.Maui.ViewModels;

/// <summary>
/// ViewModel para la gestión de Medicamentos
/// </summary>
public partial class MedicamentosViewModel : BaseViewModel
{
    [ObservableProperty]
    private ObservableCollection<Medicine> _medicamentos = new();

    [ObservableProperty]
    private Medicine? _selectedMedicamento;

    [ObservableProperty]
    private bool _canEdit;

    [ObservableProperty]
    private bool _isRefreshing;

    [ObservableProperty]
    private string _searchText = string.Empty;

    private List<Medicine> _allMedicamentos = new();

    public MedicamentosViewModel(IAuthService authService, IApiService apiService) 
        : base(authService, apiService)
    {
        Title = "Medicamentos";
    }

    public async Task InitializeAsync()
    {
        CanEdit = await AuthService.IsInAnyRoleAsync(
            Constants.RoleAdmin, Constants.RoleFarmaceutico);
        await LoadMedicamentosAsync();
    }

    [RelayCommand]
    public async Task LoadMedicamentosAsync()
    {
        if (IsBusy) return;

        try
        {
            IsBusy = true;
            IsRefreshing = true;

            var result = await ApiService.GetMedicamentosAsync();

            if (result.Success && result.Data != null)
            {
                _allMedicamentos = result.Data
                    .OrderBy(m => m.Name)
                    .ToList();
                ApplyFilters();
            }
            else
            {
                await ShowErrorAsync(result.Message ?? "Error al cargar medicamentos");
            }
        }
        catch (Exception ex)
        {
            await ShowErrorAsync($"Error: {ex.Message}");
        }
        finally
        {
            IsBusy = false;
            IsRefreshing = false;
        }
    }

    partial void OnSearchTextChanged(string value)
    {
        ApplyFilters();
    }

    private void ApplyFilters()
    {
        var filtered = _allMedicamentos.AsEnumerable();

        if (!string.IsNullOrWhiteSpace(SearchText))
        {
            var search = SearchText.ToLower();
            filtered = filtered.Where(m =>
                m.Name.ToLower().Contains(search) ||
                (m.Description?.ToLower().Contains(search) ?? false) ||
                (m.NationalCode?.ToLower().Contains(search) ?? false));
        }

        Medicamentos = new ObservableCollection<Medicine>(filtered);
    }

    [RelayCommand]
    private async Task SelectMedicamentoAsync(Medicine medicamento)
    {
        SelectedMedicamento = medicamento;
        
        var options = CanEdit 
            ? new[] { "Ver detalles", "Editar nombre/descripción", "Ajustar stock" } 
            : new[] { "Ver detalles" };
        
        var action = await Shell.Current.DisplayActionSheetAsync(
            medicamento.Name,
            "Cancelar",
            null,
            options);

        switch (action)
        {
            case "Ver detalles":
                await ShowMedicamentoDetailsAsync(medicamento);
                break;
            case "Editar nombre/descripción":
                await EditMedicamentoAsync(medicamento);
                break;
            case "Ajustar stock":
                await AjustarStockAsync(medicamento);
                break;
        }
    }

    private async Task ShowMedicamentoDetailsAsync(Medicine m)
    {
        var details = $"Nombre: {m.Name}\n" +
                      $"Descripción: {m.Description ?? "N/A"}\n" +
                      $"Stock: {m.StockQuantity} {m.Unit}\n" +
                      $"Estado: {m.StockStatus}\n" +
                      $"Código Nacional: {m.NationalCode ?? "N/A"}";

        await Shell.Current.DisplayAlertAsync("Detalles del Medicamento", details, "Cerrar");
    }

    private async Task EditMedicamentoAsync(Medicine medicamento)
    {
        // Editar nombre
        var nuevoNombre = await Shell.Current.DisplayPromptAsync(
            "Editar Medicamento",
            "Nombre del medicamento:",
            initialValue: medicamento.Name,
            maxLength: 200);

        if (string.IsNullOrEmpty(nuevoNombre)) return;

        // Editar descripción
        var nuevaDescripcion = await Shell.Current.DisplayPromptAsync(
            "Editar Medicamento",
            "Descripción (máximo 1000 caracteres):",
            initialValue: medicamento.Description ?? "",
            maxLength: 1000);

        // Puede ser vacía la descripción
        if (nuevaDescripcion == null) return;

        await ExecuteAsync(async () =>
        {
            medicamento.Name = nuevoNombre;
            medicamento.Description = string.IsNullOrWhiteSpace(nuevaDescripcion) ? null : nuevaDescripcion;
            
            var result = await ApiService.ActualizarMedicamentoAsync(medicamento);

            if (result.Success)
            {
                await ShowSuccessAsync("Medicamento actualizado");
                await LoadMedicamentosAsync();
            }
            else
            {
                await ShowErrorAsync(result.Message ?? "Error al actualizar medicamento");
            }
        });
    }

    private async Task AjustarStockAsync(Medicine medicamento)
    {
        var input = await Shell.Current.DisplayPromptAsync(
            "Ajustar Stock",
            $"Stock actual: {medicamento.StockQuantity}\nIngrese el nuevo stock:",
            placeholder: medicamento.StockQuantity.ToString(),
            keyboard: Keyboard.Numeric);

        if (string.IsNullOrEmpty(input)) return;

        if (!int.TryParse(input, out var newStock) || newStock < 0)
        {
            await ShowErrorAsync("Stock inválido");
            return;
        }

        await ExecuteAsync(async () =>
        {
            medicamento.StockQuantity = newStock;
            var result = await ApiService.ActualizarMedicamentoAsync(medicamento);

            if (result.Success)
            {
                await ShowSuccessAsync("Stock actualizado");
                await LoadMedicamentosAsync();
            }
            else
            {
                await ShowErrorAsync(result.Message ?? "Error al actualizar stock");
            }
        });
    }

    [RelayCommand]
    private async Task CreateMedicamentoAsync()
    {
        if (!CanEdit)
        {
            await ShowErrorAsync("No tiene permisos para crear medicamentos.");
            return;
        }

        // Nombre del nuevo medicamento
        var nombre = await Shell.Current.DisplayPromptAsync(
            "Nuevo Medicamento",
            "Nombre del medicamento:",
            maxLength: 200);

        if (string.IsNullOrWhiteSpace(nombre)) return;

        // Descripción
        var descripcion = await Shell.Current.DisplayPromptAsync(
            "Nuevo Medicamento",
            "Descripción (opcional, máximo 1000 caracteres):",
            maxLength: 1000);

        if (descripcion == null) return;

        // Seleccionar unidad de medida
        var unidades = new[] { "Unidades", "ml (Mililitros)", "Sobres", "Cápsulas", "Ampollas", "Comprimidos" };
        var unidadSeleccionada = await Shell.Current.DisplayActionSheetAsync(
            "Unidad de medida",
            "Cancelar",
            null,
            unidades);

        if (string.IsNullOrEmpty(unidadSeleccionada) || unidadSeleccionada == "Cancelar") return;

        // Convertir la selección a valor simple
        var unidad = unidadSeleccionada switch
        {
            "ml (Mililitros)" => "ml",
            _ => unidadSeleccionada.ToLower()
        };

        // Stock inicial
        var stockStr = await Shell.Current.DisplayPromptAsync(
            "Nuevo Medicamento",
            "Stock inicial:",
            placeholder: "0",
            keyboard: Keyboard.Numeric);

        if (string.IsNullOrEmpty(stockStr)) return;
        if (!int.TryParse(stockStr, out var stock) || stock < 0)
        {
            await ShowErrorAsync("Stock inválido");
            return;
        }

        try
        {
            IsBusy = true;
            
            var nuevoMed = new Medicine
            {
                Name = nombre,
                Description = string.IsNullOrWhiteSpace(descripcion) ? null : descripcion,
                StockQuantity = stock,
                Unit = unidad
            };
            
            var result = await ApiService.CrearMedicamentoAsync(nuevoMed);

            if (result.Success)
            {
                await ShowSuccessAsync("Medicamento creado");
                // Recargar la lista directamente sin usar LoadMedicamentosAsync
                var reloadResult = await ApiService.GetMedicamentosAsync();
                if (reloadResult.Success && reloadResult.Data != null)
                {
                    _allMedicamentos = reloadResult.Data
                        .OrderBy(m => m.Name)
                        .ToList();
                    ApplyFilters();
                }
            }
            else
            {
                await ShowErrorAsync(result.Message ?? "Error al crear medicamento");
            }
        }
        catch (Exception ex)
        {
            await ShowErrorAsync($"Error: {ex.Message}");
        }
        finally
        {
            IsBusy = false;
        }
    }

    [RelayCommand]
    private async Task RefreshAsync()
    {
        ApiService.InvalidateMedicamentosCache();
        await LoadMedicamentosAsync();
    }
}
